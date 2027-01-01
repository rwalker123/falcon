extends Node

## Headless gate for the **client → server COMMAND path** — the direction `decode_guard` does not
## cover.
##
## ## The gap this closes
##
## `decode_guard` proves the client reads what the server sends. Nothing proved the client SENDS
## what the server reads, and the cost of that showed up in play: the sim was changed to resolve a
## band by its durable `BandId`, the client kept sending ECS `entity` bits, and **both are `u64`**.
## Nothing failed to compile, nothing failed to parse, nothing failed a test — the server looked up
## a band that did not exist and no-op'd. Every band-addressed order (`assign_labor`, `move_band`,
## `cancel_order`, `send_expedition`, `recall_expedition`) silently stopped
## working, and a human found it by playing.
##
## A grep would not have caught it: `int(band.get("entity", -1))` is perfectly valid GDScript that
## simply MEANT something different than the server thought. The only assertion that catches this
## class is a VALUE one — run the client's real emit path and check the number that comes out.
##
## ## How it works
##
## 1. Instance the real `HudLayer` + `BandCityPanel`, and push a canned snapshot roster through the
##    real ingest (`update_band_alerts` / `update_herds` / `set_grid_dimensions`) — plus a real
##    `MapView`, so the selected-unit MARKER path is exercised and not just the raw cohort dict.
## 2. Drive each band-addressed command through the code the player's click reaches, and capture the
##    payload off the HUD's own signal.
## 3. Format each captured payload with `Main`'s own `format_*` builders — the pure statics
##    `Main._on_hud_*` calls — so the recorded text is byte-for-byte what the client transmits.
## 4. Write those lines to `ui_preview_out/emitted_band_commands.json` — each as
##    `{kind, line, expected_kit}` — where **`cargo xtask command-guard` parses every one with the
##    REAL server-side parser** (`sim_runtime::command_text::parse_command_line`, the same function
##    the native `CommandBridge` runs) and asserts the band handle equals the fixture's `band_id`
##    AND the parsed kit equals `expected_kit`.
##
## **THE KIT TAIL IS ASSERTED FOR THE HANDLE'S OWN REASON.** `Main._kit_token` omits `kit <id>`
## whenever the selection equals the job default, so a line that merely PARSES says nothing about the
## kit: if `_kit_token` regressed to `""`, every drive below would still parse, `EXPECTED_KINDS` would
## still count, and this harness would report PASS while no kit ever left the client. `_record`
## therefore states, per line, which kit the parser must recover.
##
## **THE FIXTURE'S `entity` AND `band_id` ARE DELIBERATELY DIFFERENT VALUES.** If they agreed this
## harness would prove nothing at all — sending the wrong handle would produce the right number.
## That coincidence is exactly how the defect hid.
##
## **THE SHIPMENT'S MANIFEST IS ASSERTED AGAINST THE PILES IT WAS DRAWN FROM**, and the piles are
## FRACTIONAL on purpose (`TRADE_FOOD_HELD_TICKS`). The cargo row's `+` clamps a press to the pile,
## so loading one to the end leaves the EXACT held amount on the row — and the server compares
## strictly, refusing a manifest naming a tick more than the band holds. An amount ROUNDED for
## legibility is therefore a refused shipment, and nothing else here could see it: the line parses,
## names the right band and carries the right kit. Each shipment entry records `cargo_held_ticks`,
## and the Rust half quantises what the real parser recovered and compares the two.
##
##   cargo xtask command-guard                                    # the whole gate
##   godot --headless --path . res://tools/command_guard.tscn     # this half alone
##
## Exits 0 on PASS, 1 on FAIL (CI-usable). No GPU or viewport needed — nothing here renders.

const HUD_SCENE := preload("res://src/ui/HudLayer.tscn")
const BAND_PANEL_SCENE := preload("res://src/ui/BandCityPanel.tscn")
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")
## `Main`'s command-text builders are pure statics precisely so they can be reached without standing
## up the app scene — the `escape_claimant` precedent.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
## The world's kit roster, shared with both preview harnesses — one roster, one set of ids, so the
## `kit <id>` token this guard emits is the token those frames are read against.
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const JobReadout := preload("res://tools/ui_preview/job_readouts.gd")
const JobVocab := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## **THE OUTFITTING ORDER THE CARD COMMITS.** The material half is a pick list of one and the kit half
## a pre-fill of one, because what this guard reads off the line is the BAND TOKEN — a longer order
## would be more tokens saying the same thing. The carry sits well above the pre-fill's load (2 kits
## of 2 items + 4 units = 8), the client drawing a published pre-fill as-is.
const LOADOUT_MATERIALS := ["hide"]
const LOADOUT_UNITS := 4
const LOADOUT_KIT_ID := "big_game"
const LOADOUT_KIT_COUNT := 2
const LOADOUT_CARRY_CAPACITY := 42.0
## The shipped `expedition_config.carry.item_carry_weight`.
const LOADOUT_ITEM_CARRY_WEIGHT := 1.0
## The slice of the shipped material catalogue (`materials.json` `weight`, wire `carry_weight`) these
## drives load: hide is the only material either the outfit card or the trade sheet is given.
const SHIPPED_HIDE_CARRY_WEIGHT := 1.0

## The stepper face pressed to compose an order on the outfitting card. `HudWidgets` stamps no meta on
## either stepper button, so the face is the handle.
const STEPPER_PLUS_FACE := "+"

## Scratch prefs, never the player's real ones (the `band_panel_preview` rule).
const GUARD_PREFS_PATH := "user://command_guard_prefs.cfg"
const GUARD_DOCK_PREFS_PATH := "user://command_guard_dock.cfg"

const OUT_DIR := "res://ui_preview_out"
const OUT_PATH := "res://ui_preview_out/emitted_band_commands.json"

# ---- The fixture --------------------------------------------------------------------------------
#
# THE TWO HANDLES MUST NEVER BE EQUAL — see the header. They are also chosen so neither renders as a
# substring of the other, so even an eyeball of the emitted line can tell them apart.

## The band's ECS entity bits: client-local identity (selection, marker keys, the pending overlay).
## It must appear in NO emitted command.
const BAND_ENTITY := 904
## The band's durable `PopulationCohortState.bandId`: the ONE handle a command may name.
const BAND_ID := 71204

## The same pair for a detached party — `recall_expedition` takes its band id too.
const PARTY_ENTITY := 952
const PARTY_ID := 71252

const FACTION := 0
const BAND_X := 40
const BAND_Y := 20
## Where `move_band` / `send_expedition` are told to go — inside the grid, away from the band.
## The crop an off-site farm's assign names.
const OFFSITE_CROP := "wild_emmer"
const TARGET_X := 44
const TARGET_Y := 23

## The working the three deposit verbs are ordered on. **It is a MATERIAL and never a branch**: the
## wire's `material` field is what `LaborTarget::Extract` keys on, and the same token addresses the
## same working through `assign_labor extract`. `wood` deliberately — the extraction branch would let
## `quarry`'s line pass with a forestry material and this guard reads the PARSE, not the pairing, so
## the one that carries information is that all three verbs spell the tail the same way.
const DEPOSIT_MATERIAL := "wood"
const GRID_W := 80
const GRID_H := 52

## The band can work a source this far out. The far herd sits BEYOND it, which is what makes its hunt
## a work party's job.
const BAND_WORK_RANGE := 2
const BAND_IDLE_WORKERS := 6
const BAND_WORKING_AGE := 16
const BAND_SIZE := 30
## The band's children; its elders are `BAND_SIZE − BAND_WORKING_AGE − BAND_CHILDREN`, since the
## three whole brackets partition the head count.
const BAND_CHILDREN := 9
const PARTY_WORKERS := 2

const NEAR_HERD_ID := "game_deer_07"
const FAR_HERD_ID := "game_boar_04"
const FAR_HERD_X := 52
const FAR_HERD_Y := 20
## One Wild Boar's worth of food.
const FOOD_PER_ANIMAL := 4.0
## The band's largest party.
const MAX_PARTY := 8

# ---- The SHIPMENT's fixture (arc #527, issue #517) ----------------------------------------------

## The band the shipment is bound for, and the tie that lets it be. A THIRD durable id, unlike either
## of the two above so a destination confused with a sender is visible in the emitted line.
const DESTINATION_ID := 71309
const DESTINATION_LAST_SEEN_X := 46
const DESTINATION_LAST_SEEN_Y := 21
const DESTINATION_LAST_SEEN_TURN := 11
## Any strength above `TIE_STRENGTH_NONE` will do — the sheet's gate is `> 0`, and what this harness
## asserts is the LINE, not the ledger.
const TIE_STRENGTH_LIVE := 0.6

## **THE TWO PILES, AUTHORED IN THE SIM'S OWN FIXED-POINT TICKS** (`Scalar`, 10^6 to the unit) rather
## than as decimals, because the whole assertion is about the last digits: the Rust half compares what
## the server parser reconstructs against these exact integers.
##
## **21.050001 IS ADVERSARIAL ON PURPOSE, twice over.** A tenth rounds it UP to 21.1, which the server
## refuses outright; and flooring it onto the fixed-point grid alone still emits `21.050001`, which the
## parser's `f32` round-trip lands one tick ABOVE the pile. Only an amount that also backs off the
## 32-bit wire's own rounding survives, which is what `Main.cargo_wire_amount` does.
const TRADE_FOOD_HELD_TICKS := 21_050_001
## The material pile, fractional for the first of those two reasons. A batch is one pile of one
## material AT ONE RATING, so this one carries its reading like a real store row.
const TRADE_HIDE_HELD_TICKS := 4_567_891
## **THE HAY PILE, and the reason it is the biggest number here** (issue #590). Hay is quoted on a
## far coarser scale than food - a band's fodder larder runs in the tens where its provisions run in
## the twenties - so this is what a real store looks like, and what makes the press ceiling below a
## real question rather than a formality. Fractional for the same adversarial reason as the food
## pile: `%.1f` rounds `84.050001` UP to `84.1`, which the server refuses outright.
const TRADE_FODDER_HELD_TICKS := 84_050_001
const TRADE_HIDE_MATERIAL := "hide"
const TRADE_HIDE_AXIS := "tough"
const TRADE_HIDE_AXIS_VALUE := 0.9
const TRADE_HIDE_AXIS_BAND := "excellent"

## The shipment pack levers, sized so both piles fit at the drive's party — the meter gates the send,
## and a cargo this harness cannot send emits no line to parse.
const TRADE_PER_WORKER_CARRY := 120.0
## Hay's own pack-space price, the shipped `expedition_config.carry.fodder_carry_weight`. Stated so
## the meter this drive has to get past prices the hay row the way the server will, and so the pack
## above holds all three piles at once.
const TRADE_FODDER_CARRY_WEIGHT := 0.5

## The most `+` presses one cargo row may take before the drive gives up. **A TOOLING CEILING, NOT A
## GAME RULE** - it exists so a row whose `+` stops disabling fails HERE instead of spinning the
## harness forever, and it must sit above the largest pile still driven by pressing.
##
## The whole-unit step (`COMPOSE_CARGO_STEP`) makes the press count the pile's own size, and the
## ~84-unit HAY pile is what had this at 128. **The hay row is now filled by its `Max` button**
## (issue #620), which is one press and the control a player actually uses on a load that size, so
## the bound is back to covering the two piles this drive still steps: the ~21-unit food one (22
## presses) and the ~4.5-unit hide one (5).
##
## **THE PRESS PATH IS KEPT ON THOSE TWO ON PURPOSE.** It is the only path that leaves the band's
## EXACT holding on the row - `Max` floors to a tenth - and the exact holding is the whole subject of
## the manifest assertions below: `21.050001` is a value `%.1f` rounds UP past the pile and the
## fixed-point floor alone still reconstructs above it. Driving every row with `Max` would leave this
## gate comparing whole tenths against whole tenths, which any rounding survives.
const CARGO_LOAD_MAX_PRESSES := 32

## Frames to let the HUD/panel rebuild between drives. Nothing renders, so this is layout settling
## only — the controls have to exist before a button can be pressed.
const SETTLE_FRAMES := 3
## The worker count the split drive leaves the stepper at. Any value clear of the floors will do —
## this guard asserts the LINE the client builds, not whether the sim would accept it.
const SPLIT_WORKERS := 5

# ---- Recording ----------------------------------------------------------------------------------

var _hud: Node = null
var _panel: Node = null
var _emitted: Array = []
var _failures: Array = []

func _ready() -> void:
	NarrativeForkPanel.config_path_override = GUARD_PREFS_PATH
	DirAccess.remove_absolute(ProjectSettings.globalize_path(GUARD_PREFS_PATH))
	BandCityPanel.config_path_override = GUARD_DOCK_PREFS_PATH
	DirAccess.remove_absolute(ProjectSettings.globalize_path(GUARD_DOCK_PREFS_PATH))

	_hud = HUD_SCENE.instantiate()
	add_child(_hud)
	_panel = BAND_PANEL_SCENE.instantiate()
	add_child(_panel)
	_hud.set_band_city_panel(_panel)

	_connect_recorders()
	MaterialCarry.set_catalogue([{"id": TRADE_HIDE_MATERIAL, "carry_weight": SHIPPED_HIDE_CARRY_WEIGHT}])

	await _settle()
	_hud.set_grid_dimensions({"width": GRID_W, "height": GRID_H, "wrap_horizontal": false})
	_hud.update_herds(_herd_fixtures())
	_hud.update_band_alerts([_band_fixture(), _party_fixture()])
	# The kit roster, so every compose sheet below resolves a real selection and the `kit <id>` tail
	# is a token the REAL parser has to accept rather than one the client never emits.
	_hud.update_kit_roster(BandFx.kit_roster_fixture(),
		BandFx.KIT_DEFAULT_HUNT, BandFx.KIT_DEFAULT_FORAGE,
		BandFx.KIT_DEFAULT_SCOUT,
		BandFx.KIT_DEFAULT_EXPEDITION)
	# The band's TIES, which are what the shipment form draws its destinations from — a sheet with no
	# live tie renders a sentence instead of a send, and the trade drive would have nothing to press.
	_hud.update_connections(_connection_fixtures())
	await _settle()

	await _drive_assign_labor()
	await _drive_cancel_order()
	await _drive_move_band()
	await _drive_send_expedition()
	await _drive_recall_expedition()
	await _drive_split_band()
	await _drive_far_herd_assign_labor()
	await _drive_assign_labor_kits()
	await _drive_work_priority()
	_drive_band_order()
	_drive_warrior_verbs()
	_drive_warn_off()
	_drive_chief_proposal()
	_drive_tribe_scout()
	_drive_tribe_rename()
	await _drive_stop_labor()
	await _drive_unqueue()
	_assert_retired_kit_verbs()
	await _drive_send_trade_expedition()
	_drive_road_verbs()
	_drive_deposit_verbs()
	_drive_tile_verbs()
	_drive_abandon_working()
	await _drive_road_abandon()
	await _drive_set_starting_loadout()
	await _drive_bench_queue()
	await _drive_bench_kit_orders()
	await _drive_diplomacy()
	await _drive_assign_leader()
	_drive_supply_verbs()

	_assert_every_command_emitted()
	_assert_every_role_is_emittable()
	_write_emitted()
	_finish()

# ---- Drivers ------------------------------------------------------------------------------------
#
# Each drives the path a player's click actually takes, as far up as the harness can reach without a
# real mouse. Where a payload is built inside an inline `pressed` lambda (the compose sheets' commits)
# the REAL button is pressed, found by its meta — a face is live copy, so text is the one thing that
# cannot identify it.
#
# **THE BAND VERBS ARE DRIVEN FORM-FIRST** (issue #529): the verb opens its sheet in the band's own
# drawer (`_hud.allocation_panel`), its Send arms the map pick, and the click on the target commits.

## A leader picker opens only its first section: unfold the rest, so every leader has a row to press. A press
## rebuilds the list, so each arrow is found afresh.
func _open_picker_sections(sheet: LeaderSheet) -> void:
	while true:
		var closed := sheet.find_children("*", "Button", true, false).filter(func(fold: Node) -> bool:
			return not fold.is_queued_for_deletion() and not bool(fold.get_meta(HudTribeVocab.FOLD_META, true)))
		if closed.is_empty():
			return
		(closed[0] as Button).pressed.emit()
		await _settle()

## **`assign_leader`** (#956) in its three shapes - a band post, a tribe post, and a tribe post that leaves a
## band post to be filled - each sent by pressing the real sheet's confirm button, so the payload is the one the
## controller composes. Runs last: it replaces the roster.
func _drive_assign_leader() -> void:
	var tribe := {"tribe_id": LEADER_TRIBE_ID, "tribe_name": "Reedwater tribe",
		"tribe_member_bands": [BAND_ID], "tribe_leader_id": LEADER_STAND_IN, "tribe_leader_acting": true,
		"tribe_leader_acting_turns_left": 3, "leader_id": LEADER_STAND_IN, "leader_name": "Orrin",
		"leader_kind": 1, "leaders_earned": 1}
	var band := _band_fixture()
	band.merge(tribe, true)
	var leaders: Array = []
	for row in [[LEADER_STAND_IN, "Orrin", 31.0, HudLeaderVocab.POST_BAND, BAND_ID],
			[LEADER_FREE, "Hale", 44.0, HudLeaderVocab.POST_POOL, 0]]:
		leaders.append({"id": row[0], "name": row[1], "specialty": "civic", "specialty_word": "Civic Leader",
			"experience": row[2], "experience_by_kind": [{"specialty": "civic", "specialty_word": "Civic Leader",
				"points": row[2], "help": 0.0, "help_at_home": 0.0}], "stage": "middle_aged", "statistics": [], "army": {}, "home_kind": HudLeaderVocab.HOME_BAND, "home_id": BAND_ID, "home_name": "Band 1",
			"post_kind": row[3], "post_id": row[4]})
	_hud.update_leaders(leaders)
	_hud.update_band_alerts([band])
	await _settle()
	var controller: LeaderController = _hud._leaders
	var tribe_key := LeaderRules.tribe_key(LEADER_TRIBE_ID)
	var band_key := LeaderRules.band_key(BAND_ID)
	var want := [
		["assign_leader %d %d band=%d" % [FACTION, LEADER_FREE, BAND_ID], band_key, LEADER_FREE],
		["assign_leader %d %d tribe=%d" % [FACTION, LEADER_FREE, LEADER_TRIBE_ID], tribe_key, LEADER_FREE],
		["assign_leader %d %d tribe=%d fill=%d" % [FACTION, LEADER_STAND_IN, LEADER_TRIBE_ID, LEADER_FREE],
			tribe_key, LEADER_STAND_IN],
	]
	for entry in want:
		var before := _emitted.size()
		controller.open_picker(String(entry[1]))
		await _settle()
		await _open_picker_sections(controller.sheet())
		for row in controller.sheet().find_children("*", "Button", true, false):
			if row.get_meta(HudLeaderVocab.ROW_META, HudLeaderVocab.NO_LEADER) == int(entry[2]):
				(row as Button).pressed.emit()
		await _settle()
		for button in controller.sheet().find_children("*", "Button", true, false):
			if button.has_meta(HudLeaderVocab.APPLY_META) and not button.is_queued_for_deletion():
				(button as Button).pressed.emit()
				break
		await _settle()
		var line := String(_emitted.back()["line"]) if _emitted.size() > before else ""
		if line != String(entry[0]):
			_fail("assign_leader: sent `%s`, wanted `%s`" % [line, entry[0]])
		controller.close_sheet()
	if not MAIN_SCRIPT.format_leader_command({HudLeaderVocab.CMD_FACTION: FACTION,
			HudLeaderVocab.CMD_LEADER: LEADER_FREE}).is_empty():
		_fail("assign_leader: a line was built with no post")
	# The army forms (#956): a unit post, the pool, and the headquarters verb's three targets.
	var unit_post := {HudLeaderVocab.CMD_FACTION: FACTION, HudLeaderVocab.CMD_LEADER: LEADER_FREE,
		HudLeaderVocab.CMD_UNIT: LEADER_UNIT_ID}
	var filled := unit_post.duplicate()
	filled[HudLeaderVocab.CMD_FILL] = LEADER_STAND_IN
	for entry in [["assign_leader %d %d unit=%d" % [FACTION, LEADER_FREE, LEADER_UNIT_ID], unit_post],
			["assign_leader %d %d unit=%d fill=%d" % [FACTION, LEADER_FREE, LEADER_UNIT_ID, LEADER_STAND_IN], filled],
			["assign_leader %d %d pool" % [FACTION, LEADER_FREE], LeaderRules.pool_command(FACTION, LEADER_FREE)]]:
		var line := String(MAIN_SCRIPT.format_leader_command(entry[1]).get("line", ""))
		if line != String(entry[0]):
			_fail("assign_leader: sent `%s`, wanted `%s`" % [line, entry[0]])
	var head := {HudArmyVocab.VERB_KEY: HudArmyVocab.VERB_HEADQUARTERS, "faction": FACTION,
		HudArmyVocab.PAYLOAD_UNIT: LEADER_UNIT_ID}
	for entry in [["unit_headquarters %d %d at=4,9", {HudArmyVocab.PAYLOAD_X: 4, HudArmyVocab.PAYLOAD_Y: 9}],
			["unit_headquarters %d %d band=0", {HudArmyVocab.PAYLOAD_BAND: 0}],
			["unit_headquarters %d %d with=12", {HudArmyVocab.PAYLOAD_WITH: 12}]]:
		var payload := head.duplicate()
		payload.merge(entry[1], true)
		var want_line := String(entry[0]) % [FACTION, LEADER_UNIT_ID]
		var sent := String(MAIN_SCRIPT.format_unit_order(payload).get("line", ""))
		if sent != want_line:
			_fail("unit_headquarters: sent `%s`, wanted `%s`" % [sent, want_line])
	if not MAIN_SCRIPT.format_unit_order(head).is_empty():
		_fail("unit_headquarters: a line was built with nowhere to go")

## Stand the overlay up on `band`'s bench and hand back its place view, whose signals the verbs leave by.
func _open_bench_place(band: Dictionary) -> ProductionPlaceView:
	_hud.production().note_channel(OverlayChannels.PRODUCTION_KEY)
	_hud.production()._on_place_opened(int(band.get("entity", -1)))
	await _settle()
	return _hud.production().place_view()

## **THE BENCH QUEUE'S FOUR VERBS** (`docs/plan_crafting_and_materials.md` §7 → "The queue") —
## `bench_enqueue`, `bench_order_count`, `bench_remove`, `bench_raise`, each naming the band by its
## durable `band_id`. Driven from the Production overlay's place-view signals through the real controller and
## `HudLayer` relay, so the payload under test is the one `Main` receives; the buttons that emit those
## signals are pressed in `ui_preview`'s `production_overlay` chapter, which renders them.
##
## ⛔ **AND THE TWO LINES THE SERVER WOULD REFUSE ARE NOT BUILT**: an order of zero, and a raise
## of an unset order, which `bench_raise` builds no line for (index `0` IS a valid raise).
func _drive_bench_queue() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	var crafting: ProductionPlaceView = await _open_bench_place(band)
	if crafting == null:
		_fail("bench queue: the Production overlay did not open on the fixture band")
		return
	crafting.enqueue_requested.emit(BENCH_RECIPE_ID, HudCraftingVocab.MAKE_ORDER_COUNT)
	crafting.enqueue_requested.emit(BENCH_RECIPE_ID, BENCH_SUGGESTED_COUNT)
	crafting.order_count_changed.emit(BENCH_ORDER_INDEX, BENCH_SUGGESTED_COUNT)
	crafting.order_remove_requested.emit(BENCH_ORDER_INDEX)
	crafting.order_raise_requested.emit(BENCH_ORDER_INDEX)
	await _settle()
	_hud.production().note_channel("")
	var faction := HudConst.PLAYER_FACTION_ID
	if not MAIN_SCRIPT.format_bench_enqueue({"faction": faction, "band_id": BAND_ID,
			"recipe_id": BENCH_RECIPE_ID, "count": 0}).is_empty():
		_fail("bench_enqueue: a line was built for an order of ZERO, which is not an order")
	if not MAIN_SCRIPT.format_bench_raise({"faction": faction, "band_id": BAND_ID, "order": -1}).is_empty():
		_fail("bench_raise: a line was built for an unset order")
	if MAIN_SCRIPT.format_bench_raise({"faction": faction, "band_id": BAND_ID,
			"order": HudCraftingVocab.ORDER_HEAD_INDEX}).is_empty():
		_fail("bench_raise: no line was built for index 0, which the server accepts")
	for retired in ["format_set_bench", "format_clear_bench"]:
		if _main_has_static(retired):
			_fail("the retired `%s` builder still exists on Main" % retired)

## **A WHOLE KIT AS ONE BENCH ORDER (#780)** — the picker's Start, then the two edits that move or drop
## the kit order as one, each naming the band positionally like every bench verb. Driven from the crafting
## place-view signals through the real controller and `HudLayer` relay. The order carries TWO parts so
## the line the real parser reads is the multi-part shape the picker sends, and the kit order the edits
## name is not 0 (an unset id and a dropped field both look like it).
func _drive_bench_kit_orders() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	var crafting: ProductionPlaceView = await _open_bench_place(band)
	if crafting == null:
		_fail("bench kit orders: the Production overlay did not open on the fixture band")
		return
	_hud.production().make_view().kit_enqueue_requested.emit(BENCH_KIT_ID, BENCH_KIT_COUNT,
		[BENCH_KIT_SPEARS_RECIPE, BENCH_KIT_SLED_RECIPE])
	crafting.kit_remove_requested.emit(BENCH_KIT_ORDER_ID)
	crafting.kit_raise_requested.emit(BENCH_KIT_ORDER_ID)
	crafting.kit_count_changed.emit(BENCH_KIT_ORDER_ID, BENCH_KIT_COUNT)
	crafting.move_requested.emit(0, HudCraftingVocab.NO_KIT_ORDER, HudWorkVocab.WORK_PRIORITY_HIGH, 0)
	crafting.move_requested.emit(-1, BENCH_KIT_ORDER_ID, HudWorkVocab.WORK_PRIORITY_LOW, 1)
	await _settle()
	_hud.production().note_channel("")
	var faction := HudConst.PLAYER_FACTION_ID
	if not MAIN_SCRIPT.format_bench_enqueue_kit({"faction": faction, "band_id": BAND_ID,
			"kit_id": BENCH_KIT_ID, "kits": BENCH_KIT_COUNT, "recipe_ids": []}).is_empty():
		_fail("bench_enqueue_kit: a line was built for a kit order with NO recipes")
	if not MAIN_SCRIPT.format_bench_enqueue_kit({"faction": faction, "band_id": BAND_ID,
			"kit_id": BENCH_KIT_ID, "kits": 0,
			"recipe_ids": [BENCH_KIT_SPEARS_RECIPE]}).is_empty():
		_fail("bench_enqueue_kit: a line was built for ZERO kits")
	if not MAIN_SCRIPT.format_bench_remove_kit({"faction": faction, "band_id": BAND_ID,
			"kit_order": 0}).is_empty():
		_fail("bench_remove_kit: a line was built for kit order 0, which is no kit order")
	if not MAIN_SCRIPT.format_bench_raise_kit({"faction": faction, "band_id": BAND_ID,
			"kit_order": 0}).is_empty():
		_fail("bench_raise_kit: a line was built for kit order 0, which is no kit order")
	if not MAIN_SCRIPT.format_bench_kit_count({"faction": faction, "band_id": BAND_ID,
			"kit_order": BENCH_KIT_ORDER_ID, "count": 0}).is_empty():
		_fail("bench_kit_count: a line was built for ZERO kits")
	if not MAIN_SCRIPT.format_bench_kit_count({"faction": faction, "band_id": BAND_ID,
			"kit_order": 0, "count": BENCH_KIT_COUNT}).is_empty():
		_fail("bench_kit_count: a line was built for kit order 0, which is no kit order")
	if not MAIN_SCRIPT.format_bench_move({"faction": faction, "band_id": BAND_ID, "order": 0,
			"level": "urgent", "place": 0}).is_empty():
		_fail("bench_move: a line was built for a priority word the sim does not know")
	if not MAIN_SCRIPT.format_bench_move({"faction": faction, "band_id": BAND_ID, "order": 0,
			"level": "high", "place": -1}).is_empty():
		_fail("bench_move: a line was built for a negative place")
	if not MAIN_SCRIPT.format_bench_move({"faction": faction, "band_id": BAND_ID, "kit_order": 0,
			"level": "high", "place": 0}).is_empty():
		_fail("bench_move: a line was built for neither an order nor a kit order")

## The kit the order is for, how many kits, and the one recipe per kit item.
const BENCH_KIT_ID := "big_game"
const BENCH_KIT_COUNT := 3
const BENCH_KIT_SPEARS_RECIPE := "spears"
const BENCH_KIT_SLED_RECIPE := "sled"
## The kit order the edits name — never 0, the id of "not a kit order".
const BENCH_KIT_ORDER_ID := 1

## A recipe id for the bench drive. The guard parses the line and checks its BAND; the recipe is any
## token the grammar accepts.
const BENCH_RECIPE_ID := "spears"
## A suggestion's whole count — anything above Make's one, so the two enqueue lines differ.
const BENCH_SUGGESTED_COUNT := 3
## The order the edits name. NOT the head (0), which is what an uninitialised int and a dropped field
## both look like.
const BENCH_ORDER_INDEX := 1

## ⛔ **`set_starting_loadout` NAMES A BAND NOW, WHICH IS WHY IT IS HERE AT ALL.** It used to address a
## faction and default to its band; every band has an outfitting window of its own since the per-band
## loadout arc — the spawned band's grant, and a take on the home band for every splinter a split
## makes — so the band is positional and required, and this guard is what proves the client sends the
## durable `BandId` down it rather than the ECS `entity` the picker also holds.
##
## ⛔ **DRIVEN THROUGH A ROW'S OWN `+`, BECAUSE THE CARD NO LONGER DEFERS AN ORDER.** It was the
## footer button until the outfitting draft was deleted; that control closes the card and sends
## nothing now, so pressing it captures no line at all. A stepper press is where the command is
## composed — the picks and the subject band are the controller's — so it is the only way to reach the
## code a player reaches.
##
## **THE KIT TAIL COMES OFF THE WINDOW'S OWN ROWS**, which is what the band HOLDS: the sim applies a
## band's default outfit when it makes the band, so a card that has never been touched already carries
## a kit row, and one press on a MATERIAL row sends the whole allocation — both tails at once. A
## formatter that dropped the band token would still emit a parseable line, which is exactly the
## substitution the Rust half refuses.
##
## **DRIVEN LAST**: pushing an open window earlier would stand a card up over every drive above it.
func _drive_set_starting_loadout() -> void:
	_hud.update_opening_loadout({
		"pickable_materials": LOADOUT_MATERIALS,
		"craftable_recipe_ids": [],
		"item_carry_weight": LOADOUT_ITEM_CARRY_WEIGHT,
	})
	_hud.update_band_alerts([_outfitting_band_fixture(), _party_fixture()])
	await _settle()
	_press_row_plus(String(HudLoadoutVocab.MATERIAL_ROW_META), LOADOUT_MATERIALS[0])
	await _settle()

## The band fixture with an OPEN GRANT window on it — the turn-one shape. **Its allocation is what the
## band already holds**, the default outfit the sim applied at its creation, and the carry is large
## enough to leave room for the press below (the client draws a published allocation as-is and the sim
## is what clamps it, so a carry under it would be a fixture no server can send).
func _outfitting_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["loadout_window"] = {
		"open": true,
		"carry_capacity": LOADOUT_CARRY_CAPACITY,
		"goods_allowance": LOADOUT_CARRY_CAPACITY,
		"parent_band_id": 0,
		"kits": [{"kit_id": LOADOUT_KIT_ID, "count": LOADOUT_KIT_COUNT}],
		"materials": [{"material_id": LOADOUT_MATERIALS[0], "units": LOADOUT_UNITS}],
		"parent_item_supply": [],
		"parent_material_supply": [],
	}
	return band

## `assign_labor` — **THE TARGETED HUNT GRAMMAR WITH NO `kit` TAIL**, which is the line a player who
## has never touched a kit picker emits and the byte-identical twin of every `assign_labor` sent
## before the picker existed. `_drive_assign_labor_kits` below emits the TAILED forms; this is the
## other parse, and the two are not the same line in front of the real parser.
##
## ⛔ **IT USED TO BE DRIVEN THROUGH `Hud.quick_assign_hunters`, THE MAP'S DOUBLE-CLICK QUICK-HUNT**,
## *"which is fully public and resolves the band itself, so this is the whole chain: snapshot roster
## → `_resolve_assign_band` → `_emit_assign_labor`."* That shortcut is retired — it fired on the
## INSPECT gesture and committed the band's whole idle pool with no confirmation and no useful-crew
## cap — and the wire coverage is re-pointed here rather than dropped with it. `_drive_move_band`
## still drives `_resolve_assign_band`, and does it the harder way (off the map marker).
##
## ⛔ **AND IT IS NOT DRIVEN THROUGH THE COMPOSE SHEET AT THE JOB DEFAULT**, which is the other way
## to reach an untailed line: `_record` FAILS a drive that composes the default outright — *"the
## token is legitimately omitted and the assertion could never fail; that is a fixture error"* — so
## that route cannot produce this line under this guard by construction. An EMPTY selection is the
## honest driver: `Main._kit_token` omits on `kit_id == ""` as well, and `_record` skips its
## job-default check on an empty expectation rather than being satisfied by one.
func _drive_assign_labor() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT, PARTY_WORKERS,
		int(band.get("current_x", 0)), int(band.get("current_y", 0)), NEAR_HERD_ID,
		SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE,
		KitRoster.NO_KIT_ID)
	await _settle()

## `cancel_order` — the Work zone's "Unassign all work". The HUD relays the BAND DICT itself here
## (there is no HUD-side payload build), so `Main.format_cancel_order` is what reads the handle, and
## the band handed to it is the one the panel holds.
func _drive_cancel_order() -> void:
	_hud.cancel_order_requested.emit(_hud._band_labor.panel_band(), "work")
	await _settle()

## `move_band` — SELECT THE BAND ON THE MAP FIRST, so `_resolve_assign_band` returns the MapView
## MARKER rather than the raw cohort. That is the harder half of the contract: the marker is a
## rebuilt copy, so a `band_id` missing from `MapView._rebuild_unit_markers` emits band 0 while every
## snapshot-path drive still passes.
func _drive_move_band() -> void:
	_select_band_marker_from_map()
	await _settle()
	_hud._targeting.begin_move_band()
	_hud._targeting.try_dispatch({"x": TARGET_X, "y": TARGET_Y})
	await _settle()

## `send_expedition` — the Scout verb: a party outfitted with a KIT on the sheet that opens in the
## band's own drawer, its send pressed (which arms the tile pick), then the click on the target.
##
## **A NON-DEFAULT KIT, so the line carries the `kit <id>` tail rather than omitting it.**
## `Main._kit_token` omits the token when the selection equals the job default — which is the shipped
## case and is byte-identical to the pre-picker line — so composing `ranging` here would assert
## nothing about the kit at all. The hunt drives take the same precaution for the same
## reason, and `_record` fails loudly if a drive ever composes the default by accident.
func _drive_send_expedition() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	_open_verb_sheet(HudComposeVocab.COMPOSE_MISSION_SCOUT)
	_hud._bandpanel._role_kit_ids[_hud._bandpanel._role_kit_key(band, KitRoster.JOB_EXPEDITION)] = \
		BandFx.KIT_ID_NONE
	_hud._bandpanel._send_expedition_count = PARTY_WORKERS
	_hud._bandpanel.rerender()
	await _settle()
	_press_meta_button(_sheet_root(), HudWidgets.SEND_EXPEDITION_CONFIRM_META,
		"scout verb sheet")
	await _settle()
	_hud.notify_targeting_click({"x": TARGET_X, "y": TARGET_Y})
	await _settle()

## Open a verb's sheet for the panel band: the band selected on its own hex (the map's `unit_selected`
## hop, which this headless gate has no map to make), then the verb — the sheet mounts in its drawer.
func _open_verb_sheet(mission: String) -> void:
	var band: Dictionary = _hud._band_labor.panel_band().duplicate(true)
	var tile := SourceForecast.band_tile(band)
	band["tile_info"] = {"x": tile.x, "y": tile.y, "visibility_state": "active"}
	_hud.show_unit_selection(band)
	_hud._bandpanel.dispatch_verb(mission, _hud._band_labor.panel_band())

## Where the open verb's sheet stands: the big view for Scout, Trade and Split, else the left card.
func _sheet_root() -> Node:
	var forms: BandFormController = _hud._jobs.forms
	return forms.view if forms.is_open() else _hud.allocation_panel

## Step a form's spinner (`strangers`, `mode`) to `id` by its own arrow.
func _press_choice(id: String, block: String, where: String) -> void:
	var forms: BandFormController = _hud._jobs.forms
	for _press in HudDealingsVocab.CHOICE_COUNT:
		var spinner := _find_meta_control_in(forms.view, HudDealingsVocab.CHOICE_META)
		var found := false
		for node: Node in _all_with_meta(forms.view, HudDealingsVocab.CHOICE_META):
			if node.find_child(block + "_next", true, false) != null:
				spinner = node as Control
				found = true
		if not found:
			break
		if String(spinner.get_meta(HudDealingsVocab.CHOICE_META)) == id:
			return
		var arrow := spinner.find_child(block + "_next", true, false) as Button
		if arrow.disabled:
			break
		arrow.pressed.emit()
	_fail("diplomacy: the %s offers no live `%s` choice" % [where, id])

## The trade form's `+` for the asked good `key`, turning to the page that holds it.
func _press_ask(key: String) -> void:
	var forms: BandFormController = _hud._jobs.forms
	for _page in forms.view.pages():
		for node: Node in _all_with_meta(forms.view, HudDealingsVocab.LEG_STEP_META):
			if node is Button and String(node.get_meta(HudDealingsVocab.LEG_STEP_META)) == key \
					and (node as Button).text == LookStyle.RAISE_GLYPH:
				(node as Button).pressed.emit()
				return
		var next := forms.view.find_child("page_next", true, false) as Button
		if next == null or next.disabled:
			break
		next.pressed.emit()
	_fail("diplomacy: the trade form asks for no `%s`" % key)

## `recall_expedition` — the parties zone's row `✕` (its confirm dialog wraps this same call).
func _drive_recall_expedition() -> void:
	_hud._bandpanel._on_recall_expedition_pressed(_party_fixture())
	await _settle()

## `split_band` — the parties zone's Form-a-new-band sheet, driven against the BAND rather than a
## party: fission divides the band where it stands, so the payload names the band the sheet was
## opened on and the worker count the stepper was left at.
func _drive_split_band() -> void:
	_hud._bandpanel._on_split_band_pressed(_band_fixture(), SPLIT_WORKERS)
	await _settle()

## **A HERD PAST THE APRON COMMITS `assign_labor`** — the herd's job, `Start` pressed on a herd
## beyond the band's `band_work_range` (`docs/plan_civilization_steps.md` §One work party). The gate
## proves the far job emits the ordinary hunt line the real parser takes.
##
## **TWO OPENS**, for the reason the kit drives state: the first is the source change (which drops the
## composed kit so the herd's own default stands), the second draws the job on the kit written between
## them.
func _drive_far_herd_assign_labor() -> void:
	var herd := _far_herd_fixture()
	# The job stands in the hex's panel, so the herd is selected on its hex.
	herd["tile_info"] = {"x": FAR_HERD_X, "y": FAR_HERD_Y, "visibility_state": "active"}
	_hud.show_herd_selection(herd)
	await _settle()
	_hud._drawercompose.open_herd_job(String(herd["id"]))
	await _settle()
	_hud._compose.set_hunt_kit_id(BandFx.KIT_ID_NONE)
	_hud._drawercompose.open_herd_job(String(herd["id"]))
	_hud._jobs.open_big()
	await _settle()
	if not JobReadout.press(_hud._jobs.view, JobVocab.START):
		_fail("far herd job: no `%s` to press" % JobVocab.START)
	await _settle()
	_hud._jobs.close()
	await _settle()

## `assign_labor` with the KIT TAIL, on ALL THREE grammars. The drive
## above emits the untailed line (it names no kit, so the job default stands and the token is
## omitted); this one emits the tailed twin of each, which is what puts `kit <id>` in front
## of the real parser on the forage grammar's two optional positionals, on the hunt grammar, and on a
## BAND-WIDE role's otherwise closed four-token tail.
##
## It reaches `HudLayer._emit_assign_labor` DIRECTLY rather than through a compose sheet, and that is
## deliberate: what is under test here is the LINE, and the two compose sheets' own kit plumbing is
## asserted in the preview harnesses, where the picker can be read back. Standing up a tile card here
## would buy a second copy of that coverage and a forage fixture this file has no other use for.
func _drive_assign_labor_kits() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT, PARTY_WORKERS,
		int(band.get("current_x", 0)), int(band.get("current_y", 0)), NEAR_HERD_ID,
		SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE,
		BandFx.KIT_ID_NONE)
	await _settle()
	# **MIGRATION MODE — the bare `follow` token, rendered LAST (after `kit <id>`)** on the hunt line
	# (`docs/plan_roaming_bands.md`). Driven through the real emitter so the line the real parser
	# reads is the one the box sends, and the position is asserted on the text: the parser lifts
	# `follow` out of the tail, but an emitter that put it before `kit` or before the worker count
	# would put a bare word where a positional is read.
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT, PARTY_WORKERS,
		int(band.get("current_x", 0)), int(band.get("current_y", 0)), NEAR_HERD_ID,
		SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE,
		BandFx.KIT_ID_NONE, PackedStringArray(), true)
	await _settle()
	_assert_follow_token_is_last(band)
	# **LEAVE THE KILL — the bare `leave_kill` token**, which only an Everything floor can send. Driven
	# through the real emitter so the real parser reads the line the ticked sheet sends.
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT, PARTY_WORKERS,
		int(band.get("current_x", 0)), int(band.get("current_y", 0)), NEAR_HERD_ID,
		SourceForecast.FLOOR_MIN, "", SourceForecast.IMPROVEMENT_NONE,
		BandFx.KIT_ID_NONE, PackedStringArray(), false, true)
	await _settle()
	# **THE NEED ROW — `hunt <herd> <floor> 0 follow`** (hunting by need): a followed hunt row with NO
	# standing workers, which the sim musters a crew for on its own. Driven through the real emitter so
	# the real parser reads the zero-count line the ticked sheet sends.
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_HUNT, HudComposeVocab.NEED_ROW_STANDING_HANDS,
		int(band.get("current_x", 0)), int(band.get("current_y", 0)), NEAR_HERD_ID,
		SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE,
		BandFx.KIT_ID_NONE, PackedStringArray(), true)
	await _settle()
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_FORAGE, PARTY_WORKERS,
		TARGET_X, TARGET_Y, "", SourceForecast.DEFAULT_HARVEST_FLOOR, "",
		SourceForecast.IMPROVEMENT_NONE, BandFx.KIT_ID_NONE)
	await _settle()
	# **THE OFF-SITE FARM'S ASSIGN — a forage line that NAMES A CROP** (issue #175). On ground that is not
	# a gathering site the server takes a forage crew only with `species` set, and that same command queues
	# the farm build; a bare gather there is refused. The crop rides `forage <x> <y> <floor> <species>
	# <workers>`, so this puts the species positional in front of the real parser.
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_FORAGE, PARTY_WORKERS,
		TARGET_X, TARGET_Y, "", SourceForecast.DEFAULT_HARVEST_FLOOR, OFFSITE_CROP,
		SourceForecast.IMPROVEMENT_NONE, BandFx.KIT_ID_NONE)
	await _settle()
	# **THE FOURTH GRAMMAR — the deposit branches' take row** (arc #583).
	# `assign_labor <f> <b> extract <x> <y> <material> [floor] <n>`, where the MATERIAL rides the
	# `species` token and is not optional: one tile can hold two workings, so a line naming only the
	# tile names neither of them.
	#
	# **THE FLOOR ARRIVED WITH THE ESCAPEMENT DIAL** (issue #650) and rides forage's own position after
	# the material, a validated NUMBER the retired stance words are refused by name against. This
	# drive names no kit, so the tail closes after the worker count; the kit-tailed shape is driven
	# third, below.
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_EXTRACT, PARTY_WORKERS,
		TARGET_X, TARGET_Y, "", SourceForecast.DEFAULT_HARVEST_FLOOR, DEPOSIT_MATERIAL,
		SourceForecast.IMPROVEMENT_NONE, KitRoster.NO_KIT_ID)
	await _settle()
	# ⛔ **…AND THE SAME GRAMMAR WITH THE FLOOR OMITTED, which is what a FINITE working sends** (PR
	# #651 review). The sheet offers no dial there, so the player named no floor and the token is
	# dropped rather than filled with the sheet's default — the sim answers what silence means, and on
	# ground that never renews it answers `STRIP_IT_BARE`. **Both forms are driven because they are two
	# LINES**: the parser reads `<material> [floor] <workers>` positionally, so an emitter that dropped
	# the token where a floor WAS named would put the floor in the worker slot, and one that kept it
	# where none was named would parse perfectly and store a choice nobody made.
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_EXTRACT, PARTY_WORKERS,
		TARGET_X, TARGET_Y, "", SourceForecast.FLOOR_UNNAMED, DEPOSIT_MATERIAL,
		SourceForecast.IMPROVEMENT_NONE, KitRoster.NO_KIT_ID)
	await _settle()
	# **…AND WITH THE KIT TOKEN** (issue #663). The roster's `extract` job lists the Sled, Woodcutting and
	# Stone kits, so the deposit sheet mounts a picker and its selection rides the tail as
	# `kit <id>` after the worker count — the named pair the parser lifts out before the positional
	# `[floor] <workers>` is read. `none` is the pick because it is the one an omitted token would get
	# wrong: an absent token means the working's own derived kit, so a bare-handed crew MUST name it.
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_EXTRACT, PARTY_WORKERS,
		TARGET_X, TARGET_Y, "", SourceForecast.DEFAULT_HARVEST_FLOOR, DEPOSIT_MATERIAL,
		SourceForecast.IMPROVEMENT_NONE, BandFx.KIT_ID_NONE)
	await _settle()
	# **THE FIFTH GRAMMAR — A TILE-SOURCED IMPROVEMENT'S CREW ROW** (belief's monument, food stores' pit).
	# `assign_labor <f> <b> tile <branch> <x> <y> <n>`, the BRANCH riding the `species` token and not
	# optional, and NO kit token (the sim refuses one on a tile row). Both shipped branches are driven:
	# the grammar is the catalog's, so two branches are one grammar asked twice.
	for tile_branch in TILE_BRANCHES:
		_hud._emit_assign_labor(band, HudConst.LABOR_KIND_TILE, PARTY_WORKERS,
			TARGET_X, TARGET_Y, "", SourceForecast.FLOOR_UNNAMED, String(tile_branch),
			SourceForecast.IMPROVEMENT_NONE, KitRoster.NO_KIT_ID)
		await _settle()
	# **THE BAND IMPROVEMENT'S CREW LINE** (a drying rack): `assign_labor <f> <b> band <branch> <n>`, the
	# branch riding the `species` token, no tile, no floor and no kit. Driven with workers 0, which is
	# what the rack's Build button emits, once per band-kind branch.
	for band_branch in BAND_BRANCHES:
		_hud._emit_assign_labor(band, HudConst.LABOR_KIND_BAND, 0, -1, -1, "",
			SourceForecast.FLOOR_UNNAMED, String(band_branch),
			SourceForecast.IMPROVEMENT_NONE, KitRoster.NO_KIT_ID)
		await _settle()
	# **THE THIRD GRAMMAR — A BAND-WIDE ROLE, AND EVERY ROLE, NOT A REPRESENTATIVE ONE.**
	# `assign_labor <faction> <band> <role> <workers>` takes no tile, no herd, no floor and no
	# species, so its tail is CLOSED but for the kit token.
	#
	# The roles share an arm in the SIM, but the sim is not the only gate: `sim_runtime::command_text::
	# parse_command_line` enumerates them SEPARATELY, in another crate, and the client's native bridge runs
	# that parser BEFORE it sends. So every role is driven here, not one standing for all.
	#
	# **SO THE LIST IS THE CLAIM.** Every role `Main.format_assign_labor` can emit is driven, and a
	# role added there without being added here fails `_assert_every_role_is_emittable` below rather
	# than failing in play.
	for role in ASSIGN_LABOR_ROLES:
		# A band-wide role is swept BARE: the sim refuses a `kit` token on `roadwork` by name, and a
		# parser-level guard cannot see that refusal.
		var kit := BandFx.KIT_ID_NONE
		_hud._emit_assign_labor(band, String(role), PARTY_WORKERS, -1, -1, "",
			SourceForecast.DEFAULT_HARVEST_FLOOR, "", SourceForecast.IMPROVEMENT_NONE, kit)
		await _settle()

## **`work_priority` — A SITE CREW'S MARK**, in its three forms: the patch, the herd and the working.
## ⛔ **NO ROAD FORM**: a road has no crew to rank and the server refuses it by name, so the client
## must build NO line for one — asserted, beside the three that must parse.
## **`band_order` - THE CHIEF'S ORDERS** (#860). `BandOrdersController` is the one emitter behind every
## button on the Work tab and the sheets, so it is driven through its own sends and each payload is run
## through `Main.format_band_order`: the text must be the grammar `sim_runtime::command_text` parses.
## The chief's proposal verbs, off the same orb signal the HUD relays: Approve names the band alone, Not now
## names the build key too (a tile build's key carries its tile).
func _drive_chief_proposal() -> void:
	var orb: TurnOrb = _hud._turnorb._turn_orb
	orb.proposal_action_requested.connect(func(p: Dictionary) -> void:
		_record("%s_proposal" % String(p.get("action", "")), p, MAIN_SCRIPT.format_chief_proposal(p)))
	for action in ["approve", "defer"]:
		orb._on_proposal_pressed(action, {"band_id": BAND_ID, "faction": HudConst.PLAYER_FACTION_ID,
			"build_key": "food_stores:storage_pit@9,4"})

## **`tribe_scout <faction> <band> <range>`** — a tribe member's scout stepper (#862), sent in place of
## the `assign_labor ... scout` the sim refuses for a band in a tribe. Driven through the panel's own
## emitter, with the band named positionally like every other band verb.
func _drive_tribe_scout() -> void:
	var panel: BandPanelController = _hud._bandpanel
	panel.tribe_scout_requested.connect(func(p: Dictionary) -> void:
		_record("tribe_scout", p, MAIN_SCRIPT.format_tribe_scout(p)))
	panel._emit_tribe_scout({"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID, "entity": 1,
		"tribe_name": "Sandreach tribe"}, TRIBE_SCOUT_RANGE)

## The range the tribe-scout drive sends, in tiles past the local range.
const TRIBE_SCOUT_RANGE := 4

## **`tribe_rename <faction> <band> <bare name>`** - the header pencil on a tribe or city page, addressed by the
## first member band. Driven through the panel controller's own emitter.
func _drive_tribe_rename() -> void:
	var panel: BandPanelController = _hud._bandpanel
	var send := func(p: Dictionary) -> void:
		_record("tribe_rename", p, MAIN_SCRIPT.format_tribe_command(p))
	panel.tribe_command_requested.connect(send)
	panel._emit_tribe_command({HudTribeVocab.ACTION_KEY: HudTribeVocab.COMMAND_RENAME,
		HudTribeVocab.RENAME_KEY: TRIBE_RENAME_TO}, [{"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID,
		"entity": 1}])
	panel.tribe_command_requested.disconnect(send)

## The name the rename drive sends: two words, so the line carries the rest of itself as the name.
const TRIBE_RENAME_TO := "Old Velmar"

func _drive_band_order() -> void:
	var controller := BandOrdersController.new(_hud._band_labor)
	var seen: Array = []
	controller.band_order_requested.connect(func(payload: Dictionary) -> void:
		seen.append(payload)
		_record("band_order", payload, MAIN_SCRIPT.format_band_order(payload)))
	var band := {"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID, "entity": 1}
	controller.send_set(band, "stone", 30, "high")
	controller.send_set(band, "food", 21, "low")
	controller.send_release(band, "stone")
	controller.send_claim(band, "stone")
	controller.send_release(band, "food", {"x": 71, "y": 18})
	controller.send_claim(band, "food", {"herd_id": NEAR_HERD_ID})
	var want := [
		"band_order %d %d stone set 30 high" % [HudConst.PLAYER_FACTION_ID, BAND_ID],
		"band_order %d %d food set 21 low" % [HudConst.PLAYER_FACTION_ID, BAND_ID],
		"band_order %d %d stone release" % [HudConst.PLAYER_FACTION_ID, BAND_ID],
		"band_order %d %d stone claim" % [HudConst.PLAYER_FACTION_ID, BAND_ID],
		"band_order %d %d food release 71 18" % [HudConst.PLAYER_FACTION_ID, BAND_ID],
		"band_order %d %d food claim %s" % [HudConst.PLAYER_FACTION_ID, BAND_ID, NEAR_HERD_ID],
	]
	if seen.size() != want.size():
		_fail("band_order: %d payloads for %d sends" % [seen.size(), want.size()])
		return
	for i in range(want.size()):
		var line := String(MAIN_SCRIPT.format_band_order(seen[i]).get("line", ""))
		if line != want[i]:
			_fail("band_order: send %d rendered `%s`, wanted `%s`" % [i, line, want[i]])
	if not MAIN_SCRIPT.format_band_order({"band_id": BAND_ID, "kind": "stone", "action": "set",
			"target": 5, "priority": "none"}).is_empty():
		_fail("band_order: a priority outside High/Normal/Low built a line")

## **`warrior_settings` and `battle_order`** (`docs/plan_battles.md`) -- the Warrior card's three
## settings (each sent alone, then all together) and a battle's orders, run through the builders and
## so through the real parser. The refusals beside them: a militia word the grammar lacks, a retreat
## ordered of the militia, the pack, and a payload that names no setting must each build NO line.
## WARN OFF A SOURCE (#844): every new verb and every new form of an old one, through the real parser.
## The warned people's band: the BandId the line must carry, and a different ECS entity handle.
const WARN_DEST := {"destination_band_id": 31, "destination_entity": 32}

func _drive_warn_off() -> void:
	var tile := {"kind": HudWarnVocab.SOURCE_TILE, "x": 66, "y": 12, "herd_id": ""}
	var herd := {"kind": HudWarnVocab.SOURCE_HERD, "x": 0, "y": 0, "herd_id": "herd-9"}
	var base := {"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID, "dest_band": 31, "people": "Brackfolk",
		"source_words": "the land"}
	var food := [{"id": "food", "is_material": false, "amount": 4.0}]
	for source in [tile, herd]:
		var demand := base.duplicate()
		demand.merge({"command": HudWarnVocab.COMMAND_DEMAND_LEAVE, "source": source, "envoy": 2 if source == herd else 0})
		_record("demand_leave", demand, MAIN_SCRIPT.format_diplomacy_command(demand), {}, WARN_DEST)
		var stay := base.duplicate()
		stay.merge({"command": HudWarnVocab.COMMAND_OFFER_STAY, "source": source, "turns": 5, "pay": food})
		_record("offer_stay", stay, MAIN_SCRIPT.format_diplomacy_command(stay), {}, WARN_DEST)
	var peace := base.duplicate()
	peace.merge({"command": HudWarnVocab.COMMAND_PROPOSE_PEACE, "envoy": 2, "give": []})
	_record("propose_peace", peace, MAIN_SCRIPT.format_diplomacy_command(peace), {}, WARN_DEST)
	var peace_road := peace.duplicate()
	peace_road["envoy"] = 0
	_record("propose_peace", peace_road, MAIN_SCRIPT.format_diplomacy_command(peace_road), {}, WARN_DEST)
	var peace_goods := peace.duplicate()
	peace_goods["give"] = food
	_record("propose_peace", peace_goods, MAIN_SCRIPT.format_diplomacy_command(peace_goods), {}, WARN_DEST)
	var counter := {"command": HudDealingsVocab.COMMAND_ANSWER_DEALING, "faction": HudConst.PLAYER_FACTION_ID,
		"dealing_id": 7, "answer": HudDealingsVocab.ANSWER_COUNTER, "turns": 5, "pay": food}
	_record("answer_dealing", counter, MAIN_SCRIPT.format_diplomacy_command(counter), {}, {"expected_dealing_id": 7, "expected_reply": "counter_stay"})
	for source in [tile, herd]:
		var march := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_MARCH, "unit": 5,
			HudArmyVocab.PAYLOAD_TARGET: 31, HudArmyVocab.PAYLOAD_SOURCE: source}
		_record("unit_march", march, MAIN_SCRIPT.format_unit_order(march))
	var party_source := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_WAR_PARTY,
		HudArmyVocab.PAYLOAD_BAND: BAND_ID, HudArmyVocab.PAYLOAD_WARRIORS: 3, HudArmyVocab.PAYLOAD_TARGET: 31,
		HudArmyVocab.PAYLOAD_SOURCE: tile}
	_record("war_party", party_source, MAIN_SCRIPT.format_unit_order(party_source))
	var raze := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_SOURCE, "unit": 5,
		HudArmyVocab.PAYLOAD_SOURCE_ORDER: HudWarnVocab.SOURCE_ORDER_RAZE}
	_record("unit_source", raze, MAIN_SCRIPT.format_unit_order(raze))
	var take := raze.duplicate()
	take[HudArmyVocab.PAYLOAD_SOURCE_ORDER] = HudWarnVocab.SOURCE_ORDER_TAKE
	take[HudArmyVocab.PAYLOAD_BAND] = 0
	_record("unit_source", take, MAIN_SCRIPT.format_unit_order(take))
	var unaimed := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_SOURCE, "unit": 5}
	if not MAIN_SCRIPT.format_unit_order(unaimed).is_empty():
		_fail("unit_source: a line was built with no order")

func _drive_warrior_verbs() -> void:
	var base := {"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID}
	for settings in [
			{"defence": 0.8}, {"militia": 3}, {"pursue": true},
			{"front": HudBattleVocab.FRONT_WEAR_DOWN},
			{"defence": 0.25, "militia": 0, "pursue": false,
				"front": HudBattleVocab.FRONT_STRIKE_HARD}]:
		var payload := base.duplicate()
		payload.merge(settings)
		_record("warrior_settings", payload, MAIN_SCRIPT.format_warrior_settings(payload))
	for order in [
			{"group": "army", "order": "hold"}, {"group": "army", "order": "retreat", "pursue": true},
			{"group": "militia", "order": "regroup"}, {"group": "militia", "order": "hold", "pursue": false},
			{"group": "army", "order": "hold", "front": HudBattleVocab.FRONT_WEAR_DOWN},
			{"group": "militia", "order": "regroup", "pursue": false, "front": HudBattleVocab.FRONT_STRIKE_HARD}]:
		var payload := base.duplicate()
		payload.merge(order)
		_record("battle_order", payload, MAIN_SCRIPT.format_battle_order(payload))
	# `unit_attack <f> <unit> <enemy_unit>` (a chase of a SIGHTED army), and its refusal without an army.
	var attack := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_ATTACK, "unit": 5,
		HudArmyVocab.PAYLOAD_ENEMY: 900}
	_record("unit_attack", attack, MAIN_SCRIPT.format_unit_order(attack))
	if not MAIN_SCRIPT.format_unit_order({"faction": 0, "verb": HudArmyVocab.VERB_ATTACK, "unit": 5}).is_empty():
		_fail("unit_attack: a line was built with no army to attack")
	# `unit_station <f> <unit> <band>` (band id 0 is a real band), and its refusal without a band.
	for station_band in [0, 31]:
		var station := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_STATION, "unit": 5,
			HudArmyVocab.PAYLOAD_BAND: station_band}
		_record("unit_station", station, MAIN_SCRIPT.format_unit_order(station))
	if not MAIN_SCRIPT.format_unit_order({"faction": 0, "verb": HudArmyVocab.VERB_STATION, "unit": 5}).is_empty():
		_fail("unit_station: a line was built with no band to stand at")
	# `war_party <f> <band> <count> <target_band>` and `... unit=<enemy_unit>`: exactly one target.
	var party_band := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_WAR_PARTY,
		HudArmyVocab.PAYLOAD_BAND: BAND_ID, HudArmyVocab.PAYLOAD_WARRIORS: 3, HudArmyVocab.PAYLOAD_TARGET: 31}
	_record("war_party", party_band, MAIN_SCRIPT.format_unit_order(party_band))
	var party_army := {"faction": HudConst.PLAYER_FACTION_ID, "verb": HudArmyVocab.VERB_WAR_PARTY,
		HudArmyVocab.PAYLOAD_BAND: BAND_ID, HudArmyVocab.PAYLOAD_WARRIORS: 3,
		HudArmyVocab.PAYLOAD_TARGET_UNIT: 900}
	_record("war_party", party_army, MAIN_SCRIPT.format_unit_order(party_army))
	var party_both := party_army.duplicate()
	party_both[HudArmyVocab.PAYLOAD_TARGET] = 31
	var party_neither := party_band.duplicate()
	party_neither.erase(HudArmyVocab.PAYLOAD_TARGET)
	for refused_party in [party_both, party_neither]:
		if not MAIN_SCRIPT.format_unit_order(refused_party).is_empty():
			_fail("war_party: a line was built without exactly one target: %s" % refused_party)
	var no_line := [
		MAIN_SCRIPT.format_warrior_settings(base),
		MAIN_SCRIPT.format_warrior_settings({"band_id": BAND_ID, "militia": -1}),
		MAIN_SCRIPT.format_warrior_settings({"band_id": BAND_ID, "front": "sideways"}),
		MAIN_SCRIPT.format_battle_order({"band_id": BAND_ID, "group": "militia", "order": "retreat"}),
		MAIN_SCRIPT.format_battle_order({"band_id": BAND_ID, "group": "pack", "order": "hold"}),
	]
	for refused in no_line:
		if not (refused as Dictionary).is_empty():
			_fail("warrior verbs: a payload the grammar refuses built a line: %s" % refused)

func _drive_work_priority() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	for model in [
			{"x": TARGET_X, "y": TARGET_Y, "herd_id": ""},
			{"x": -1, "y": -1, "herd_id": NEAR_HERD_ID},
			{"kind": HudConst.LABOR_KIND_EXTRACT, "x": TARGET_X, "y": TARGET_Y, "herd_id": "",
				"material": DEPOSIT_MATERIAL}]:
		_hud._bandpanel._commit_work_priority(band, model, HudWorkVocab.WORK_PRIORITY_HIGH)
		await _settle()
	if not MAIN_SCRIPT.format_work_priority({
			"faction": HudConst.PLAYER_FACTION_ID, "band_id": BAND_ID,
			"x": TARGET_X, "y": TARGET_Y, "road": true, "level": HudWorkVocab.WORK_PRIORITY_HIGH,
		}).is_empty():
		_fail("work_priority: a line was built for a ROAD, which has no crew to rank")

## **`stop_labor` - A STAFFED ROW'S END** (#871), in the three forms a live control can name: the patch, the
## herd and the working. It is emitted by the compose sheet's `Stop working here`
## (`DrawerComposeController._emit_stop_labor`, reached through the HUD's `_drawercompose`, relayed on
## `HudLayer.stop_labor_requested`). The tile-branch, camp-stores and roadwork forms were the retired work
## inspector's, so no control names them any more.
func _drive_stop_labor() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	for model in [
			{"kind": SourceForecast.LABOR_KIND_FORAGE, "x": TARGET_X, "y": TARGET_Y, "herd_id": ""},
			{"kind": SourceForecast.LABOR_KIND_HUNT, "x": -1, "y": -1, "herd_id": NEAR_HERD_ID},
			{"kind": HudConst.LABOR_KIND_EXTRACT, "x": TARGET_X, "y": TARGET_Y, "herd_id": "",
				"material": DEPOSIT_MATERIAL}]:
		_hud._drawercompose._emit_stop_labor(band, String(model["kind"]), int(model["x"]),
			int(model["y"]), String(model["herd_id"]), String(model.get("material", "")))
		await _settle()

## **`unqueue` — THE WITHDRAWAL**, in the four forms a queue row can name: patch, herd, working, road.
func _drive_unqueue() -> void:
	var band: Dictionary = _hud._band_labor.panel_band()
	for model in [
			{"kind": SourceForecast.LABOR_KIND_FORAGE, "x": TARGET_X, "y": TARGET_Y, "herd_id": ""},
			{"kind": SourceForecast.LABOR_KIND_HUNT, "x": -1, "y": -1, "herd_id": NEAR_HERD_ID},
			{"kind": HudConst.LABOR_KIND_EXTRACT, "x": TARGET_X, "y": TARGET_Y, "herd_id": "",
				"material": DEPOSIT_MATERIAL},
			{"kind": HudConst.LABOR_KIND_ROADWORK, "x": TARGET_X, "y": TARGET_Y, "herd_id": "", "road": true}]:
		_hud._rungcard.emit_unqueue(band, model)
		await _settle()
	# A BAND improvement's withdrawal, `unqueue <f> <band_id> branch=<id>`, from the Work tab's Stop
	# button (`BandPanelController._emit_band_improvement_unqueue`) -- the only `branch=` line the client
	# emits; it names its band, which the server's parser reads positionally.
	for band_branch in BAND_BRANCHES:
		_hud._bandpanel._emit_band_improvement_unqueue(band, String(band_branch))
		await _settle()
	_hud._band_labor._pending_labor.clear()

## ⛔ **`build_kit` AND `upkeep_kit` ARE RETIRED END TO END** (`docs/plan_site_crews.md`) — the server's
## parser refuses both, so the client must build no line for either and emit neither signal.
func _assert_retired_kit_verbs() -> void:
	for method in ["format_build_kit", "format_upkeep_kit"]:
		if _main_has_static(method):
			_fail("the retired `%s` builder still exists on Main" % method)
	for sig in ["build_kit_requested", "upkeep_kit_requested"]:
		if _hud.has_signal(sig):
			_fail("the HUD still declares the retired `%s` signal" % sig)

func _main_has_static(method: String) -> bool:
	var script: Script = MAIN_SCRIPT
	for entry in script.get_script_method_list():
		if String((entry as Dictionary).get("name", "")) == method:
			return true
	return false

## `send_trade_expedition` (arc #527, issue #517) — the parties compose sheet's FIFTH mission, and the
## one drive whose subject is an AMOUNT rather than a handle.
##
## **THE CARGO IS LOADED THROUGH THE ROWS' OWN `+`, TO THE END OF EACH PILE**, which is the whole
## point: `_set_cargo_amount` clamps a press to what the band holds, so the last press leaves the
## exact fractional held amount on the row — the documented one-press way to load a pile the stepper's
## whole-unit step cannot reach. What is under test is the AMOUNT the client then spells, so a drive
## that wrote the manifest directly would test its own arithmetic instead of the sheet's.
##
## The destination is the map click the open sheet rings — on where the tie last saw the band, the only
## position the client holds for a band it is tied to but does not command.
func _drive_send_trade_expedition() -> void:
	_hud._selection.clear()
	# ⛔ **DROP THE ROLE SWEEP'S OPTIMISTIC OVERLAY FIRST, or this drive is testing the wrong band.**
	# `_drive_assign_labor_kits` above puts `PARTY_WORKERS` on EVERY band-wide role, and each of those
	# is recorded as a pending assignment the instant it is emitted — so by the time the sweep ends,
	# the fixture band's whole workforce is optimistically spoken for and `effective_idle` is 0. The
	# parties compose sheet does not render at a compose pool of 0 (there is nobody to send), so this
	# drive found no destination row, no cargo rows and no confirm button, and reported four failures
	# about a shipment form that had simply not been drawn.
	#
	# **It bit when the `roadwork` role landed** (arc #532), which is the sweep's sixth entry and the
	# one that took the pool past zero — but the coupling was there all along and the next role would
	# have found it again. `reconcile_pending` at a later turn is exactly what a fresh snapshot does
	# to these entries, so the drive starts from the band the wire describes rather than from the
	# previous drive's optimism.
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	_open_verb_sheet(HudComposeVocab.COMPOSE_MISSION_TRADE)
	await _settle()
	await _load_whole_pile(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	# **THE HAY ROW IS DRIVEN BESIDE THE FOOD ONE, and that is the point of driving it at all**
	# (issue #590): both are commodities with `is_material` false, so the only thing keeping a hay
	# press out of the `food` token is the row's own id. The emitted line is checked against the
	# fodder pile by name, so a formatter that merged them fails here.
	#
	# **It goes through `Max` rather than 85 presses** (issue #620) - the control a player reaches for
	# on a pile this size, and the one whose amount has been through `_trade_row_max` and the floor to
	# a tenth. So this line carries BOTH spellings of a composed amount: two rows floored by the wire
	# formatter off an exact holding, and one already floored by the sheet.
	await _load_pile_with_max(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL)
	await _load_whole_pile(TRADE_HIDE_MATERIAL)
	# **THE DESTINATION IS PICKED ON THE MAP FIRST, AND THE SEND IS THE ORDER.** The open sheet rings
	# every live tie's band, a click on one sets the destination, and only then is the Send live.
	_hud.notify_targeting_click({"x": DESTINATION_LAST_SEEN_X, "y": DESTINATION_LAST_SEEN_Y})
	await _settle()
	_press_meta_button(_sheet_root(), HudWidgets.SEND_TRADE_CONFIRM_META, "trade verb sheet")
	await _settle()

## Press one cargo row's `+` until the pile is loaded whole — the button DISABLES at the ceiling, which
## is the harness's signal that the clamp has left the exact held amount on the row.
func _load_whole_pile(needle: String) -> void:
	var presses := 0
	while presses < CARGO_LOAD_MAX_PRESSES:
		var plus := _cargo_control(_sheet_root(), needle, HudWidgets.CARGO_CONTROL_PLUS)
		if plus == null:
			_fail("no cargo row for `%s` on the shipment sheet" % needle)
			return
		if plus.disabled:
			break
		plus.pressed.emit()
		presses += 1
		await _settle()
	if presses == 0 or presses >= CARGO_LOAD_MAX_PRESSES:
		_fail("the cargo row for `%s` never filled (%d presses) — the pile must be loadable and its `+` must stop"
			% [needle, presses])

## Fill one cargo row through its `Max` button (issue #620) — one press, and the button must DISABLE
## on the rebuilt row, which is the harness's signal that the amount it set really is the row's
## ceiling. A `Max` that answered a press with nothing would otherwise leave this drive emitting a
## manifest line for a row at zero, which `format_send_trade_expedition` drops silently.
func _load_pile_with_max(needle: String) -> void:
	var button := _cargo_control(_sheet_root(), needle, HudWidgets.CARGO_CONTROL_MAX)
	if button == null:
		_fail("no cargo row for `%s` on the shipment sheet, or its row offers no `Max`" % needle)
		return
	if button.disabled:
		_fail("the `Max` on the cargo row for `%s` was disabled before the row was loaded — the band holds this pile and the pack has room for it"
			% needle)
		return
	button.pressed.emit()
	await _settle()
	var settled := _cargo_control(_sheet_root(), needle, HudWidgets.CARGO_CONTROL_MAX)
	if settled == null or not settled.disabled:
		_fail("`Max` on the cargo row for `%s` did not take the row to its ceiling — the button must come back disabled"
			% needle)

## One control of the cargo row whose name label contains `needle`, found by the two metas the row
## carries (`HudWidgets.CARGO_ROW_KEY_META` on the row, `CARGO_CONTROL_META` on each control).
##
## **IT USED TO WALK CHILDREN POSITIONALLY — the `+` was "the row's last child" — and that is exactly
## what a fourth control broke** (issue #620): the walk found the new `Max` button and pressed it
## believing it was the `+`, which loads a whole pile per press and reports nothing. A meta is the
## only handle that survives a control joining the row.
##
## The match is a GOOD's main line (`CARGO_GOOD_ROW_META`) whose name contains `needle`, case
## insensitively — a material good is named `Hide` where its id is `hide`.
func _cargo_control(root: Node, needle: String, control: String) -> Button:
	if root is HBoxContainer and (root as HBoxContainer).has_meta(HudWidgets.CARGO_GOOD_ROW_META) \
			and _names_good(root, needle):
		for child in root.get_children():
			if child is Button and String(child.get_meta(
					HudWidgets.CARGO_CONTROL_META, "")) == control:
				return child as Button
	for child in root.get_children():
		var found := _cargo_control(child, needle, control)
		if found != null:
			return found
	return null

## Does a good's main line carry a Label naming `needle`?
func _names_good(root: Node, needle: String) -> bool:
	for child in root.get_children():
		if child is Label and (child as Label).text.findn(needle) >= 0:
			return true
		if not (child is Button) and _names_good(child, needle):
			return true
	return false

## Push the band through a REAL MapView and click its hex, so the HUD's selected unit is the marker
## `_rebuild_unit_markers` built — not the cohort dict the snapshot path holds.
func _select_band_marker_from_map() -> void:
	var view: Node2D = Node2D.new()
	view.set_script(MAP_VIEW_SCRIPT)
	add_child(view)
	var terrain: Array = []
	terrain.resize(GRID_W * GRID_H)
	terrain.fill(0)
	view.display_snapshot({
		"grid": {"width": GRID_W, "height": GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": [_band_fixture()],
	})
	view.unit_selected.connect(_hud.show_unit_selection)
	view.handle_hex_click(BAND_X, BAND_Y, MOUSE_BUTTON_LEFT)
	view.unit_selected.disconnect(_hud.show_unit_selection)
	view.queue_free()

## Press a confirm found BY META, never by face — every launch button in this client wears its own
## verdict as its text. **Each mission has its OWN meta**, and that is not tidiness: a search for
## "the send button" on a parties compose sheet could not tell which MISSION it had just launched,
## and the two emit different signals with non-interchangeable payloads.
func _press_meta_button(root: Node, meta: String, where: String) -> void:
	var button := _find_meta_button(root, meta)
	if button == null:
		_fail("no `%s` confirm button found in the %s" % [meta, where])
		return
	if button.disabled:
		_fail("the %s's confirm is disabled — the fixture order must be launchable" % where)
		return
	button.pressed.emit()

## Press the `+` of one stepper row, found by the row's own meta VALUE and then by the stepper's face.
## The row is identified by meta because a face carries live numbers; the `+` inside it is identified
## by its face because `HudWidgets.add_stepper_controls` stamps no meta on either button.
func _press_row_plus(meta: String, row_id: String) -> void:
	var row := _find_meta_row(_hud, meta, row_id)
	if row == null:
		_fail("no `%s` row for `%s` to press" % [meta, row_id])
		return
	var plus := _find_button_by_text(row, STEPPER_PLUS_FACE)
	if plus == null or plus.disabled:
		_fail("the `%s` row's `+` is missing or disabled" % row_id)
		return
	plus.pressed.emit()

func _find_meta_row(node: Node, meta: String, row_id: String) -> Control:
	if node is Control and (node as Control).has_meta(meta) \
			and str((node as Control).get_meta(meta)) == row_id:
		return node as Control
	for child in node.get_children():
		var found := _find_meta_row(child, meta, row_id)
		if found != null:
			return found
	return null

func _find_button_by_text(node: Node, face: String) -> Button:
	if node is Button and (node as Button).text == face:
		return node
	for child in node.get_children():
		var found := _find_button_by_text(child, face)
		if found != null:
			return found
	return null

## The first Control under `node` carrying `meta` — a row, not a button.
func _find_meta_control_in(node: Node, meta: String) -> Control:
	if node is Control and node.has_meta(meta):
		return node as Control
	for child in node.get_children():
		var found := _find_meta_control_in(child, meta)
		if found != null:
			return found
	return null

func _find_meta_button(node: Node, meta: String) -> Button:
	if node is Button and node.has_meta(meta):
		return node
	for child in node.get_children():
		var found := _find_meta_button(child, meta)
		if found != null:
			return found
	return null

# ---- Recording ----------------------------------------------------------------------------------

func _connect_recorders() -> void:
	_hud.assign_labor_requested.connect(func(p: Dictionary) -> void:
		_record("assign_labor", p, MAIN_SCRIPT.format_assign_labor(p)))
	_hud.move_band_requested.connect(func(p: Dictionary) -> void:
		_record("move_band", p, MAIN_SCRIPT.format_move_band(p)))
	_hud.send_expedition_requested.connect(func(p: Dictionary) -> void:
		_record("send_expedition", p, MAIN_SCRIPT.format_send_expedition(p), {}, _take_expectation()))
	_hud.recall_expedition_requested.connect(func(p: Dictionary) -> void:
		_record("recall_expedition", p, MAIN_SCRIPT.format_recall_expedition(p)))
	_hud.split_band_requested.connect(func(p: Dictionary) -> void:
		_record("split_band", p, MAIN_SCRIPT.format_split_band(p)))
	_hud.work_priority_requested.connect(func(p: Dictionary) -> void:
		_record("work_priority", p, MAIN_SCRIPT.format_work_priority(p)))
	_hud.stop_labor_requested.connect(func(p: Dictionary) -> void:
		_record("stop_labor", p, MAIN_SCRIPT.format_stop_labor(p)))
	_hud.unqueue_requested.connect(func(p: Dictionary) -> void:
		_record("unqueue", p, MAIN_SCRIPT.format_unqueue(p)))
	_hud.cancel_order_requested.connect(func(band: Dictionary, scope: String) -> void:
		_record("cancel_order", band, MAIN_SCRIPT.format_cancel_order(band, scope)))
	_hud.leader_command_requested.connect(func(p: Dictionary) -> void:
		_record("assign_leader", p, MAIN_SCRIPT.format_leader_command(p)))
	_hud.abandon_requested.connect(func(p: Dictionary) -> void:
		_record("abandon", p, MAIN_SCRIPT.format_abandon(p)))
	_hud.set_starting_loadout_requested.connect(func(p: Dictionary) -> void:
		_record("set_starting_loadout", p, MAIN_SCRIPT.format_set_starting_loadout(p)))
	_hud.bench_enqueue_requested.connect(func(p: Dictionary) -> void:
		_record("bench_enqueue", p, MAIN_SCRIPT.format_bench_enqueue(p)))
	_hud.bench_order_count_requested.connect(func(p: Dictionary) -> void:
		_record("bench_order_count", p, MAIN_SCRIPT.format_bench_order_count(p)))
	_hud.bench_remove_requested.connect(func(p: Dictionary) -> void:
		_record("bench_remove", p, MAIN_SCRIPT.format_bench_remove(p)))
	_hud.bench_raise_requested.connect(func(p: Dictionary) -> void:
		_record("bench_raise", p, MAIN_SCRIPT.format_bench_raise(p)))
	_hud.bench_enqueue_kit_requested.connect(func(p: Dictionary) -> void:
		_record("bench_enqueue_kit", p, MAIN_SCRIPT.format_bench_enqueue_kit(p)))
	_hud.bench_remove_kit_requested.connect(func(p: Dictionary) -> void:
		_record("bench_remove_kit", p, MAIN_SCRIPT.format_bench_remove_kit(p)))
	_hud.bench_raise_kit_requested.connect(func(p: Dictionary) -> void:
		_record("bench_raise_kit", p, MAIN_SCRIPT.format_bench_raise_kit(p)))
	_hud.bench_kit_count_requested.connect(func(p: Dictionary) -> void:
		_record("bench_kit_count", p, MAIN_SCRIPT.format_bench_kit_count(p)))
	_hud.bench_move_requested.connect(func(p: Dictionary) -> void:
		_record("bench_move", p, MAIN_SCRIPT.format_bench_move(p)))
	# **THE SHIPMENT RECORDS ITS PILES BESIDE ITS LINE.** They are the only thing the emitted amounts
	# mean anything against, and they are stated in the sim's own TICKS so the comparison is exact —
	# see the header. The cargo ids are the sender's own store keys, which is what the parser rebuilds.
	# **THE DIPLOMACY VERBS ARRIVE ON ONE SIGNAL**, spelled by `Main.format_diplomacy_command`, so one
	# recorder serves every one of them and the kind is the payload's own `command`. What each line must
	# say is stated by the drive just before it presses (`_expect`), and the Rust half compares the
	# parsed line with it.
	_hud.diplomacy_command_requested.connect(func(p: Dictionary) -> void:
		_record(String(p.get("command", "")), p, MAIN_SCRIPT.format_diplomacy_command(p), {},
			_take_expectation()))
	_hud.send_trade_expedition_requested.connect(func(p: Dictionary) -> void:
		_record("send_trade_expedition", p, MAIN_SCRIPT.format_send_trade_expedition(p), {
			HudConst.STORE_ITEM_PROVISIONS: TRADE_FOOD_HELD_TICKS,
			# The hay pile under the key the SERVER PARSER rebuilds for a `fodder` token
			# (`sim_runtime::commands::FODDER_CARGO_KEY`), which is what makes the Rust half's
			# comparison an exact one. A commodity line naming a key the drive never stated is
			# itself a guard failure, so a `fodder` token emitted against the food pile - the
			# defect the third account invites - cannot pass here.
			HudConst.CARGO_ITEM_FODDER: TRADE_FODDER_HELD_TICKS,
			TRADE_HIDE_MATERIAL: TRADE_HIDE_HELD_TICKS,
		}, _take_expectation()))

## ⛔ **THE ROUTE BRANCH'S TILE VERBS — the only tile commands that NAME A BAND.**
##
## `grade <faction> <band> <x> <y>` and `pave` likewise: `cultivate`/`sow`'s grammar plus a band
## token, because a patch's keeper is whoever is already foraging it and **a road has no work row at
## all**, so who will keep the tile has to be said out loud. Issuing one declares the job and names
## the keeper in the same act.
##
## **THE EXTRA TOKEN IS EXACTLY WHAT THIS GUARD EXISTS FOR.** Both handles here are `u64`-ish
## integers in a positional grammar, so a builder that emitted `cultivate`'s four-token form would
## still parse — the sim would read the BAND as the x coordinate and grade a tile nobody asked for,
## with nothing failing anywhere. The Rust half asserts the parsed band equals the fixture's
## `band_id`, and the fixture's `entity` and `band_id` are deliberately different numbers.
##
## Driven straight through `Main.format_improvement`, the pure static the compose sheet's press
## reaches: there is no road control on the shipped HUD yet, so a click path would be a fiction and
## the builder is the whole of the client's side of this verb.
## The ladder catalog the guard stands up for `format_improvement`: one verb-bearing row per shipped
## road / deposit verb carrying its branch's `source_kind`, which is what the builder shapes the
## command by (issue #175). The verb lists are HARNESS DATA here, not client routing.
const ROAD_VERBS := ["grade", "pave"]
const DEPOSIT_VERBS := ["fell", "coppice", "quarry"]
## The tile-sourced branches' ids and their build verbs, as the catalog declares them. `build <verb> <f> <x> <y>`
## names no band and no material; the crew row names the branch.
const TILE_BRANCHES := ["belief", "food_stores"]
## The band-kind (band improvement, drying rack) branches, as the catalog declares them: the crew line
## `assign_labor <f> <b> band <branch> <n>` and the `unqueue <f> <band> branch=<id>` withdrawal name them.
const BAND_BRANCHES := ["camp_stores"]
const TILE_VERBS := ["raise", "dig"]

func _ladder_catalog() -> Array:
	var rows: Array = []
	for verb in ROAD_VERBS:
		rows.append({"verb": verb, "source_kind": HudRouteVocab.SOURCE_KIND_ROAD})
	for verb in DEPOSIT_VERBS:
		rows.append({"verb": verb, "source_kind": HudRouteVocab.SOURCE_KIND_DEPOSIT})
	for verb in TILE_VERBS:
		rows.append({"verb": verb, "source_kind": HudRouteVocab.SOURCE_KIND_TILE})
	return rows

## `build raise|dig <faction> <x> <y>` -- a tile improvement names a bare tile: no band, no material.
## Driven through `Main.format_improvement`, the pure static the step card's press reaches.
func _drive_tile_verbs() -> void:
	for improvement in TILE_VERBS:
		var payload := {
			"improvement": improvement,
			"faction": HudConst.PLAYER_FACTION_ID,
			"x": TARGET_X,
			"y": TARGET_Y,
		}
		_record(String(improvement), payload, MAIN_SCRIPT.format_improvement(payload, _ladder_catalog()))

func _drive_road_verbs() -> void:
	for improvement in ROAD_VERBS:
		var payload := {
			"improvement": improvement,
			"faction": HudConst.PLAYER_FACTION_ID,
			"band_id": BAND_ID,
			"x": TARGET_X,
			"y": TARGET_Y,
		}
		_record(String(improvement), payload, MAIN_SCRIPT.format_improvement(payload, _ladder_catalog()))
	# **AND A ROAD VERB WITH NO BAND BUILDS NOTHING**, which is a refusal rather than a default: the
	# token IS the keeper, and guessing one would commit somebody else's people to a standing bill.
	# Asserted here rather than left to the parser, because a line missing its band token parses as
	# the tile form of some OTHER verb rather than failing.
	var bandless := {
		"improvement": SourceForecast.IMPROVEMENT_GRADE,
		"faction": HudConst.PLAYER_FACTION_ID,
		"x": TARGET_X,
		"y": TARGET_Y,
	}
	if not MAIN_SCRIPT.format_improvement(bandless, _ladder_catalog()).is_empty():
		_fail("grade: a road verb with no band built a line — the keeper token is not optional")

## ⛔ **THE DEPOSIT BRANCHES' THREE TILE VERBS — the only tile commands that NAME A MATERIAL** (issue
## #650). `fell <faction> <x> <y> <material>`, and `coppice` / `quarry` likewise: a working is keyed on
## the `(tile, material)` PAIR because one hex can hold two, so the material rides the tail in
## `assign_labor extract`'s own position and the two ways of addressing one working read alike. They
## name NO band — a working is backed by a `LaborTarget::Extract` row, so its keeper is already known —
## which is `cultivate`'s shape rather than `grade`'s.
##
## **THE TRAILING TOKEN IS EXACTLY WHAT THIS GUARD EXISTS FOR, and its failure mode is the sharper of
## the two the road verbs record.** A builder that dropped the material emits `cultivate`'s three-token
## form, which the sim refuses outright — so THAT one is caught by the parse alone. What is not is a
## builder that emits the material of the OTHER working on the hex, which parses perfectly and raises
## the wrong ladder; the client-side half of that is asserted where the click path is real
## (`band_panel_preview`'s `_assert_the_row_opens_the_rung_track`, which presses the ladder row on the
## rock's own roster row and requires the emitted line to name that row's tile AND its material).
##
## **DRIVEN THROUGH `Main.format_improvement`, the pure static the ladder's press reaches.** The three
## verbs have no click path in THIS harness — the ladder is opened from the Band panel's workings
## roster, which needs a deposits fixture and a rung catalog this guard stands up none of — and the
## builder is the whole of the client's grammar for them. The Rust half classifies all three
## `PlaceAddressed`, so what it asserts is the PARSE.
func _drive_deposit_verbs() -> void:
	for improvement in DEPOSIT_VERBS:
		var payload := {
			"improvement": improvement,
			"faction": HudConst.PLAYER_FACTION_ID,
			"x": TARGET_X,
			"y": TARGET_Y,
			"material": DEPOSIT_MATERIAL,
		}
		_record(String(improvement), payload, MAIN_SCRIPT.format_improvement(payload, _ladder_catalog()))
	# **AND A DEPOSIT VERB WITH NO MATERIAL BUILDS NOTHING**, which is a refusal rather than a default:
	# the material is half the working's identity and guessing one would order a rung on the other
	# working of the same hex. Asserted here rather than left to the parser for the road verbs' own
	# reason — a line missing its trailing token is a shorter line some other verb's grammar accepts.
	var materialless := {
		"improvement": SourceForecast.IMPROVEMENT_FELL,
		"faction": HudConst.PLAYER_FACTION_ID,
		"x": TARGET_X,
		"y": TARGET_Y,
	}
	if not MAIN_SCRIPT.format_improvement(materialless, _ladder_catalog()).is_empty():
		_fail("fell: a deposit verb with no material built a line — the material token is not optional")

## ⛔ **`abandon_working <faction> <x> <y> <material>` — PUTTING ONE WORKING DOWN, AND IT IS NOT
## `abandon`** (issue #650). That verb names a PLACE: it resolves a tile to a FORAGE source sim-side,
## so it does not reach a working at all, and it drops every band-of-the-faction's holding on the
## tile. This one rides the three rung verbs' OWN parser arm, so the material sits in the same
## trailing position and the tail is closed — which is exactly what this guard proves, the two
## grammars being one arm apart and therefore able to drift apart in one edit.
##
## **DRIVEN THROUGH `Main.format_abandon_working`, the pure static.** No control emits it now: the
## `HudLayer.abandon_working_requested` relay, the workings roster row's `✕` and the deposit ladder
## card's put-down row were retired, and `Stop working here` (`stop_labor`) drops a working's holding.
## What remains is the PARSE; a line naming the other working of the same hex parses perfectly here.
##
## The Rust half classifies it `PlaceAddressed` beside `abandon` and the three rung verbs, so what
## this asserts is the PARSE.
func _drive_abandon_working() -> void:
	var payload := {
		"faction": HudConst.PLAYER_FACTION_ID,
		"x": TARGET_X,
		"y": TARGET_Y,
		"material": DEPOSIT_MATERIAL,
	}
	_record("abandon_working", payload, MAIN_SCRIPT.format_abandon_working(payload))
	# **AND WITH NO MATERIAL IT BUILDS NOTHING**, the three rung verbs' own refusal: the material is
	# half the working's identity, so a line carrying only the tile would put down the OTHER working
	# on a hex that holds two. Asserted here rather than left to the parser, a three-token
	# `abandon_working` being a shorter line rather than an obviously broken one.
	var materialless := {
		"faction": HudConst.PLAYER_FACTION_ID,
		"x": TARGET_X,
		"y": TARGET_Y,
	}
	if not MAIN_SCRIPT.format_abandon_working(materialless).is_empty():
		_fail("abandon_working: a line was built with no material — the token is not optional")

## ⛔ **`abandon <faction> <x> <y>` — THE ONE VERB THIS GUARD DRIVES THAT NAMES NO BAND AT ALL**, and
## that is the sim's grammar rather than an omission: it drops every band-of-that-faction's holding on
## the tile, a forage assignment there included. The Rust half classifies it `PlaceAddressed` for the
## same reason `build_kit` is `SourceAddressed` — *this verb has no band* stays a stated fact about one
## variant instead of a hole any un-listed command falls through.
##
## **DRIVEN THROUGH THE ROADWORK ROSTER'S OWN `✕`** (arc #532, issue #600), which is a real control on
## the shipped HUD now — the road verbs above still go through `Main.format_improvement` directly
## because `grade`/`pave` have no click path yet. The roster is the ONLY surface that emits this verb
## for a road, so this is the whole of the client's side of it.
##
## The road is pushed and then cleared again: this drive runs last, but a roster block left standing
## would still be in the zone every later assertion measures.
func _drive_road_abandon() -> void:
	_hud.update_road_network([{
		"tile_x": TARGET_X, "tile_y": TARGET_Y,
		# Read the bool before the id — `0` is a real `BandId` (`native/src/dict/routes.rs`).
		"has_keeper": true, "keeper_band_id": BAND_ID, "keeper_remoteness": 1.0,
		"rung": HudRouteVocab.RUNG_KEY_DIRT_ROAD,
		"build_fraction": HudRouteVocab.ROAD_METER_COMPLETE,
		"upkeep_demand": 0.0, "upkeep_supplied": 0.0, "upkeep_shortfall": 0.0,
		"upkeep_workers_needed": 1,
		"has_neglect_grace": false, "neglect_grace_remaining": 0,
		"grants_sight": false, "friction_multiplier": 0.6, "holds_link_to_tiles": 10,
		"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE,
	}])
	_panel.set_active_tab(BandCityPanel.ZONE_WORK)
	_hud._bandpanel.rerender()
	await _settle()
	# The put-down is the road row's INSPECTOR action: a click on the row opens the card.
	var road_row := _find_meta_control_in(_panel, HudWorkVocab.ROADWORK_ROSTER_ROW_META)
	if road_row == null:
		_fail("abandon: the roadwork roster drew no row for a road this band keeps, so the verb has no emitter to drive")
		return
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	road_row.gui_input.emit(click)
	await _settle()
	var drop := _find_meta_button(_hud, HudWorkVocab.ROADWORK_ROSTER_ABANDON_META)
	if drop == null:
		_fail("abandon: a click on the road row opened no inspector put-down, so the verb has no emitter to drive")
		return
	drop.pressed.emit()
	await _settle()
	_hud.update_road_network([])
	_hud._bandpanel.rerender()
	await _settle()

## The commands whose grammar carries a `kit <id>` tail. Every OTHER kind records `expected_kit` as
## `""` — a command with no kit axis names no kit, which is what the Rust half's `NotKitBearing`
## answer means.
const KIT_BEARING_KINDS := {
	"assign_labor": true,
	# The SCOUTING party's kit — the `expedition` job's, not the hunt one's. It joined this list when
	# a ranging party stopped inheriting the hunt default and got a kit the player picks.
	"send_expedition": true,
}

## Record one emitted command. A builder that DECLINES (empty dict) is itself a failure here: every
## drive below is a well-formed order, so "nothing to send" means a handle went missing.
##
## **It records the kit the line is EXPECTED to carry**, and `cargo xtask command-guard` asserts the
## real server parser recovers exactly that. Without it the four kit drives proved only that a line
## PARSES: `Main._kit_token` regressed to `""` would leave every line valid, every `EXPECTED_KINDS`
## count intact, and the gate green while no kit ever left the client.
##
## The expectation is the DRIVE'S OWN `kit_id`, taken off the payload it composed — not a second copy
## of `_kit_token`'s rule. The one case that would make it circular is a drive composing the job
## DEFAULT, where the token is legitimately omitted and the assertion could never fail; that is a
## fixture error and fails here rather than passing quietly.
##
## `held_ticks` is the SHIPMENT's own extra: `{cargo id: ticks}` for every pile the drive composed
## from, which the Rust half compares the parsed amounts against. Empty for every other kind — a
## command with no manifest names no pile — and its absence on a shipment is a hard error there rather
## than a skip, absence being the state that silently checks nothing.
func _record(kind: String, payload: Dictionary, formatted: Dictionary,
		held_ticks: Dictionary = {}, expectation: Dictionary = {}) -> void:
	if formatted.is_empty():
		_fail("%s: Main declined to build a line — a required field was missing from %s" % [kind, payload])
		return
	_assert_both_keys(kind, formatted)
	var expected_kit := ""
	if KIT_BEARING_KINDS.has(kind):
		expected_kit = String(payload.get("kit_id", "")).strip_edges()
		var job_default := String(payload.get("default_kit_id", "")).strip_edges()
		if expected_kit != "" and expected_kit == job_default:
			_fail("%s: the drive composed the JOB DEFAULT (%s), so `Main._kit_token` omits the tail and this line asserts nothing about the kit" % [kind, expected_kit])
			return
	var entry := {"kind": kind, "line": String(formatted["line"]), "expected_kit": expected_kit}
	if not held_ticks.is_empty():
		entry["cargo_held_ticks"] = held_ticks
	# What the drive composed, for the Rust half to compare the PARSED line against (the diplomacy
	# drives state it; every other drive states none and is unchanged).
	entry.merge(expectation, true)
	_emitted.append(entry)

## `_drive_assign_leader`'s tribe and leaders.
const LEADER_UNIT_ID := 7
const LEADER_TRIBE_ID := 7
const LEADER_STAND_IN := 41
const LEADER_FREE := 42

## **EVERY `Main.format_*` RESULT CARRIES BOTH KEYS.** `Main._send_formatted_command` indexes `formatted["line"]` AND
## `formatted["message"]`, so a builder that returned only a line was a script error at the send and NOTHING left the client
## (the logistics verbs shipped that way, #1075). A non-empty result with either key missing or empty fails here.
func _assert_both_keys(kind: String, formatted: Dictionary) -> void:
	for key in ["line", "message"]:
		if String(formatted.get(key, "")).strip_edges() == "":
			_fail("%s: Main's builder returned no `%s`, so `_send_formatted_command` could not send it: %s" % [kind, key, formatted])

## **THE FIVE LOGISTICS VERBS** (#1075, #1079), driven through `SupplyController`'s own `send_*` and recorded off the HUD's relayed
## signal, so the line the server parser reads is the one `Main.format_supply_command` builds. The sender, the asker, the band whose
## goal moves and the receiver of a fill are all `BAND_ID` (never the entity); a move's receiver is `SUPPLY_OTHER_BAND_ID`, which
## the Rust half compares against `expected_to_band`.
func _drive_supply_verbs() -> void:
	_hud.supply_command_requested.connect(func(p: Dictionary) -> void:
		var extra := {}
		if String(p.get("verb", "")) == "supply_move":
			extra = {"expected_to_band": SUPPLY_OTHER_BAND_ID}
			# A fetch's receiver is the band that carries it; the store it names is stated for the parser to confirm.
			if p.has(HudStoresVocab.KEY_STORE):
				var store: Dictionary = p[HudStoresVocab.KEY_STORE]
				extra = {"expected_to_band": BAND_ID, "expected_store": "%d,%d,%s" % [int(store["x"]), int(store["y"]), String(store["branch"])]}
		elif String(p.get("verb", "")) == "store_goal":
			extra = {"expected_goal": "%d,%d,%s,%s,%s" % [int(p["x"]), int(p["y"]), String(p["branch"]), String(p["good"]),
				"clear" if bool(p.get("clear", false)) else str(int(p["value"]))]}
		_record(String(p.get("verb", "")), p, MAIN_SCRIPT.format_supply_command(p), {}, extra))
	var supply: SupplyController = _hud._supply
	supply.send_move(BAND_ID, SUPPLY_OTHER_BAND_ID, "bone", 1)
	supply.send_fill(BAND_ID, "bone")
	supply.send_fill(BAND_ID)
	supply.send_not_now(BAND_ID, "spear")
	supply.send_goal({"band_id": BAND_ID, "faction": HudConst.PLAYER_FACTION_ID}, "spear", 12)
	# THE STORE VERBS (#1077): a fetch from a storehouse (the receiver is the band that carries it) and a tribe store's goal, set and cleared.
	supply.send_fetch({"x": SUPPLY_STORE_X, "y": SUPPLY_STORE_Y, "branch": "goods_stores"}, BAND_ID, "hide", 4, "Storehouse")
	supply.send_store_goal(SUPPLY_STORE_X, SUPPLY_STORE_Y, "goods_stores", "hide", 20, false, "Storehouse")
	supply.send_store_goal(SUPPLY_STORE_X, SUPPLY_STORE_Y, "goods_stores", "hide", 0, true, "Storehouse")

## The receiver of the drive's `supply_move`: a durable band id that is not the fixture's own.
const SUPPLY_OTHER_BAND_ID := 71230
## The store the drive's fetch and goal name.
const SUPPLY_STORE_X := 35
const SUPPLY_STORE_Y := 9

## The commands this guard must see. Missing one is a failure: a driver that quietly stopped
## reaching its emit site would otherwise turn this guard green by producing nothing to check.
## **EVERY BAND-WIDE ROLE `Main.format_assign_labor` CAN EMIT.** Its own `match` arm is a literal
## list, so this is a second spelling of it — and `_assert_every_role_is_emittable` is what stops the
## two drifting: a role dropped from here is a role this guard stops parsing, which is precisely the
## hole `builders` fell through for a slice.
##
## The two SOURCE kinds (`forage`, `hunt`) are not here: they carry targets and are driven by their
## own grammars above.
##
## **`scout`'S COUNT SLOT IS A RANGE IN TILES** (#875), not a head count - the sweep drives it as one
## number on the same line shape, which is all the grammar check needs.
const ASSIGN_LABOR_ROLES := [
	HudConst.LABOR_KIND_SCOUT,
	HudConst.LABOR_KIND_WARRIOR,
	HudConst.LABOR_KIND_ROADWORK,
]

## **THE THREE RETIRED KEEPING POOLS** (`docs/plan_site_crews.md` §1) — a patch, a herd and a working
## are kept by their own crews, and the sim refuses these tokens by name. Spelled here rather than
## reached through `HudConst`, whose constants retired with the pools: an ABSENCE claim still needs a
## needle, and the builder must build NOTHING for any of them.
const RETIRED_ASSIGN_LABOR_ROLES := ["agriculture", "husbandry", "quarrywork", "builders"]

## A role name no builder knows, for the negative below.
const ASSIGN_LABOR_UNKNOWN_ROLE := "stonemason"

## The SIX TARGETED/untailed drives made before the role sweep: the untailed hunt line
## (`_drive_assign_labor`, which named the map's quick-hunt until that shortcut was retired), hunt +
## forage with a `kit <id>` tail, and the deposit branches' `extract` in BOTH of its floor shapes plus
## the kit-tailed one (issue #663).
##
## ⛔ **`extract` IS A TARGETED GRAMMAR AND NOT A ROLE, so the sweep below cannot reach it** — it names
## a tile, a material AND an optional floor, where every role in that list takes a bare worker count. It is
## driven here for the reason the whole sweep exists: a grammar the server's dispatch takes and
## `sim_runtime::command_text` does not is refused INSIDE the client, with nothing failing anywhere.
const ASSIGN_LABOR_GRAMMAR_DRIVES := 13

## …and the BARE `builders` line beside its tailed one — the exact line the pool's `+` emits — plus the
## FAR HERD's commit (`_drive_far_herd_assign_labor`), the hunt line a job past the apron sends.
const ASSIGN_LABOR_BARE_DRIVES := 1

## What `EXPECTED_KINDS` must say for `assign_labor`. Spelled here because a `const` initializer
## cannot call `Array.size()`, and re-derived at runtime so the two cannot drift.
const ASSIGN_LABOR_EXPECTED := 17

## **THE LIST ABOVE IS THE WHOLE OF WHAT THE CLIENT CAN SAY, ASSERTED RATHER THAN TRUSTED.**
##
## Two halves, and the negative is what makes the positive mean anything: every listed role must
## produce a LINE from the real builder (so the guard is driving a command the client can actually
## emit, not a string this file invented), and a role nobody knows must produce NOTHING (so the
## builder is enumerating rather than accepting anything handed to it — which would make the positive
## half vacuous).
##
## **IT CANNOT SEE A ROLE ADDED TO `format_assign_labor` AND NOT TO THIS LIST**, and nothing in
## GDScript can: the builder's arm is a `match` on literals with no reflectable set behind it. What
## it CAN do is fail the moment such a role is dropped from here, which is the direction the defect
## travelled — `builders` was in the builder and in the sim, and only the text grammar and this guard
## did not know it.
func _assert_follow_token_is_last(band: Dictionary) -> void:
	var base := {
		"faction": HudConst.PLAYER_FACTION_ID,
		"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
		"kind": SourceForecast.LABOR_KIND_HUNT, "workers": PARTY_WORKERS,
		"herd_id": NEAR_HERD_ID, "floor": SourceForecast.DEFAULT_HARVEST_FLOOR,
		"kit_id": BandFx.KIT_ID_NONE, "default_kit_id": "",
	}
	var plain := String(MAIN_SCRIPT.format_assign_labor(base).get("line", ""))
	var followed_payload := base.duplicate()
	followed_payload["move_with_herd"] = true
	var followed := String(MAIN_SCRIPT.format_assign_labor(followed_payload).get("line", ""))
	if plain == "" or plain.ends_with(" follow"):
		_fail("a hunt line without the box ticked ended `%s` — `follow` must be absent" % plain)
	if followed != plain + " follow":
		_fail("a followed hunt line read `%s`, not `%s follow` — the token rides LAST, after `kit <id>`"
			% [followed, plain])
	if not plain.contains(" kit "):
		_fail("the follow-token position check needs a kit token to sit after; got `%s`" % plain)
	# The need row: zero standing workers, still followed. The count token must read 0 and `follow` last.
	var need_payload := followed_payload.duplicate()
	need_payload["workers"] = HudComposeVocab.NEED_ROW_STANDING_HANDS
	var need := String(MAIN_SCRIPT.format_assign_labor(need_payload).get("line", ""))
	if need == "" or not need.contains(" %d" % HudComposeVocab.NEED_ROW_STANDING_HANDS) \
			or not need.ends_with(MAIN_SCRIPT.FOLLOW_TOKEN):
		_fail("a need-row hunt line read `%s`, not a zero-count line ending `follow`" % need)

func _assert_every_role_is_emittable() -> void:
	var band := _band_fixture()
	var missing: Array[String] = []
	for role in ASSIGN_LABOR_ROLES:
		var line := String(MAIN_SCRIPT.format_assign_labor({
			"faction": HudConst.PLAYER_FACTION_ID,
			"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
			"kind": String(role), "workers": PARTY_WORKERS,
		}).get("line", ""))
		if not line.begins_with("assign_labor ") or not line.ends_with(
				" %s %d" % [String(role), PARTY_WORKERS]):
			missing.append("%s -> \"%s\"" % [String(role), line])
	if not missing.is_empty():
		_fail("band-wide roles that build no assign_labor line: %s" % "; ".join(missing))
	if String(MAIN_SCRIPT.format_assign_labor({
			"faction": HudConst.PLAYER_FACTION_ID,
			"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
			"kind": ASSIGN_LABOR_UNKNOWN_ROLE, "workers": PARTY_WORKERS,
		}).get("line", "")) != "":
		_fail("`%s` built an assign_labor line, so the role list is not a list"
			% ASSIGN_LABOR_UNKNOWN_ROLE)
	for retired in RETIRED_ASSIGN_LABOR_ROLES:
		if String(MAIN_SCRIPT.format_assign_labor({
				"faction": HudConst.PLAYER_FACTION_ID,
				"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
				"kind": String(retired), "workers": PARTY_WORKERS,
			}).get("line", "")) != "":
			_fail("the retired keeping pool `%s` still builds an assign_labor line" % String(retired))
	# **AND THE EXPECTED COUNT IS RE-DERIVED FROM THE LIST**, because `EXPECTED_KINDS` has to spell it
	# as a literal: a role added to the sweep without bumping that number would leave the emit count
	# short and the failure would name the COUNT rather than the role, which is a worse error message
	# for the same mistake.
	var want := ASSIGN_LABOR_GRAMMAR_DRIVES + ASSIGN_LABOR_ROLES.size() + ASSIGN_LABOR_BARE_DRIVES
	if want != ASSIGN_LABOR_EXPECTED:
		_fail("ASSIGN_LABOR_EXPECTED is %d, but the drives add up to %d — bump it with the role list"
			% [ASSIGN_LABOR_EXPECTED, want])
	print("command_guard: %d band-wide role(s) build a line, and an unknown one builds none"
		% ASSIGN_LABOR_ROLES.size())

const EXPECTED_KINDS := {
	# The untailed hunt line (`_drive_assign_labor`, which names no kit, so the token is omitted — it
	# was the map's quick-hunt until that shortcut was retired), the two TARGETED grammars from
	# `_drive_assign_labor_kits` (hunt and forage, both with `kit <id>` on a tail that
	# had never been parsed with the token), then EVERY band-wide role once with that token — and
	# `builders` a second time BARE, which is the exact line the pool's `+` emits and the exact line
	# the text grammar refused for a slice.
	# **A LITERAL, because a `const` initializer cannot read another script's `Array.size()`** — the
	# cross-class `const` hazard `hud-modules.md` records, and it is a hard parse error rather than a
	# silent zero. `_assert_every_role_is_emittable` re-derives the sum at RUNTIME and fails if this
	# number and the role list have come apart, so the literal cannot go stale unnoticed.
	"assign_labor": ASSIGN_LABOR_EXPECTED,
	"cancel_order": 1,
	"move_band": 1,
	"send_expedition": 2,
	"recall_expedition": 1,
	# Fission's own verb. It names a BAND rather than a party, so the handle assertion is what proves
	# the client does not send entity bits down the split either.
	"split_band": 1,
	# THREE — the patch, the herd and the working; the road form is asserted to build NO line.
	"work_priority": 3,
	# THREE — the patch, herd and working forms of a staffed row's end (#871), all from the sheet's
	# `Stop working here`; the inspector's tile-branch / camp-stores / roadwork forms went with it.
	"stop_labor": 3,
	# FIVE — every form a queue row can withdraw: patch, herd, working, road, and a band improvement's
	# `branch=<id>` (one per band-kind branch in `BAND_BRANCHES`, which is one).
	"unqueue": 5,
	# ONE — the Trade verb's sheet is the shipment's only launch site, and one line carries every pile.
	"send_trade_expedition": 2,
	# EARLY DIPLOMACY (#233) — see `_drive_diplomacy`. SEVEN answers (refuse, a bare accept, an offer's
	# accept with a return, a trade counter, a treaty counter that names a new bundle, and a reply taken
	# and walked home from, each a bare accept / refuse), TWO gift
	# settings (off, on), the proposal over a link, the treaty proposal over a link, the envoy, ending a
	# treaty, and the per-people hospitality both ways.
	"answer_dealing": 8,
	"set_accept_own_gifts": 2,
	"propose_trade": 1,
	"propose_treaty": 1,
	"send_envoy": 1,
	"end_treaty": 1,
	"set_hospitality": 2,
	# ONE EACH — the route branch's two tile verbs, whose whole difference from `cultivate`/`sow` is
	# the BAND token in the middle. See `_drive_road_verbs`.
	"grade": 1,
	"pave": 1,
	# ONE EACH — the deposit branches' three tile verbs, whose whole difference from `cultivate`/`sow`
	# is the MATERIAL token on the tail. A verb dropped from the client's own list emits nothing and
	# fails here by count. See `_drive_deposit_verbs`.
	"fell": 1,
	"coppice": 1,
	"quarry": 1,
	# ONE EACH — the tile-sourced branches' build verbs (`build raise|dig <f> <x> <y>`): a bare tile, no band.
	"raise": 1,
	"dig": 1,
	# ONE — the roadwork roster's `✕`, the route branch's only `abandon` emitter and the only command
	# here that names a PLACE rather than a band.
	"abandon": 1,
	# ONE — the deposit branches' own release, which names a place AND a material. It is a separate
	# verb from `abandon` rather than a widening of it; see `_drive_abandon_working`.
	"abandon_working": 1,
	# ONE — the outfitting card's commit, the only emitter of the verb. It names a band positionally
	# since every band has a window of its own; see `_drive_set_starting_loadout`.
	"set_starting_loadout": 1,
	# TWO — Make's order of one and a suggestion's whole count; then one of each queue edit. Every one
	# names the band positionally, which is the handle this gate exists to check. See
	# `_drive_bench_queue`.
	"bench_enqueue": 2,
	"bench_order_count": 1,
	"bench_remove": 1,
	"bench_raise": 1,
	# ONE EACH — a whole kit ordered as ONE bench order (two parts, the line the picker's Start sends),
	# then the two edits that move or drop it as one. See `_drive_bench_kit_orders`.
	"bench_enqueue_kit": 1,
	"bench_remove_kit": 1,
	"bench_raise_kit": 1,
	"bench_kit_count": 1,
	# TWO - a single order dropped into a priority group, and a whole kit order dropped into one.
	"bench_move": 2,
	# ONE EACH — the chief's proposal answered from the orb: Approve (band only) and Not now (band + build key).
	"approve_proposal": 1,
	"defer_proposal": 1,
	# ONE - a tribe member's scout stepper, the only emitter of `tribe_scout`; names the band positionally.
	"tribe_scout": 1,
	# The Warrior card's settings (four alone, then all four) and a battle's orders, with and without a front.
	"warrior_settings": 5,
	"battle_order": 6,
	# The sighted-army chase.
	"unit_attack": 1,
	# The order of battle's Station…: band 0, then another band.
	"unit_station": 2,
	# The four logistics verbs (#1075), each through the controller's own `send_*`: a fill with and without a good.
	"supply_move": 2,
	"store_goal": 2,
	"supply_fill": 2,
	"supply_not_now": 1,
	"band_goal": 1,
	# The war party at a band, then at a sighted army (`unit=`).
	"war_party": 3,
	# WARN OFF A SOURCE (#844): the demand and the stay offer at a tile and at a herd, peace by road, bare by envoy and with goods, a
	# march at a tile and at a herd, and the holding unit's Raze and Take.
	"demand_leave": 2,
	"offer_stay": 2,
	"propose_peace": 3,
	"unit_march": 2,
	"unit_source": 2,
	# A band post, a tribe post, and a tribe post with the band post left behind filled. See `_drive_assign_leader`.
	"assign_leader": 3,
	# The header pencil on a tribe or city page.
	"tribe_rename": 1,
}

func _assert_every_command_emitted() -> void:
	var counts: Dictionary = {}
	for entry in _emitted:
		var kind := String(entry["kind"])
		counts[kind] = int(counts.get(kind, 0)) + 1
	for kind in EXPECTED_KINDS:
		var want := int(EXPECTED_KINDS[kind])
		var got := int(counts.get(kind, 0))
		if got != want:
			_fail("expected %d `%s` command(s), captured %d" % [want, kind, got])

func _write_emitted() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var doc := {
		# What the Rust half asserts against. Both halves are recorded so a failure report can say
		# "this is the entity, and it is what you sent" rather than only "wrong number".
		"band_id": BAND_ID,
		"band_entity": BAND_ENTITY,
		"expedition_band_id": PARTY_ID,
		"expedition_entity": PARTY_ENTITY,
		"faction": FACTION,
		"commands": _emitted,
	}
	var file := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if file == null:
		_fail("could not write %s" % OUT_PATH)
		return
	file.store_string(JSON.stringify(doc, "  "))
	file.close()
	print("command_guard: wrote %d command(s) to %s" % [_emitted.size(), OUT_PATH])
	for entry in _emitted:
		print("command_guard:   %s -> %s" % [entry["kind"], entry["line"]])

# ---- EARLY DIPLOMACY (#233) ------------------------------------------------------------------------
#
# **EVERY VERB THE DEALINGS TAB, THE PEOPLES TAB AND THE SHEETS EMIT, through the real parser.** The
# lines went through a throwaway test once; this is that test made permanent. Each drive presses the
# control a player presses and states, just before it does, what the line must say (`_expect`); the
# Rust half then compares the PARSED line with it, which is the only check that can see a counter that
# answered the wrong dealing, hospitality set toward the wrong people, or a proposal addressed to a
# destination's ENTITY (`DESTINATION_ENTITY` differs from `DESTINATION_ID` on purpose).

## The people whose band the standing link joins us to (the tie fixture's destination), and a second
## people with no road whose band is known only through a dealing.
const FOREIGN_FACTION := 1
const ENVOY_FACTION := 2
## The destination's ENTITY: the number the picker also holds, and the wrong one to send.
const DESTINATION_ENTITY := 909
const ENVOY_BAND_ID := 71510
const ENVOY_BAND_ENTITY := 920
## The pending dealings' ids.
const DEALING_OFFER := 31
const DEALING_REFUSED := 32
const DEALING_ACCEPTED := 33
const DEALING_COUNTERED := 34
const DEALING_TREATY := 35
## Two REPLIES addressed to the band: one it takes (`Take it`), one it walks home from (`Reject it`).
const DEALING_REPLY_TAKEN := 36
const DEALING_REPLY_WALKED := 37
## What the fixtures hold: the offer's cargo, the proposals' two legs, and the treaty's bundle.
const OFFER_FOOD := 6.0
const PROPOSAL_FLINT := 3.0
const PROPOSAL_FOOD := 4.0
const WILD_CARGO_STEP := 1.0
## The turn the world stands on and the one the goodwill was last reported.
const GOODWILL_CUT_WARY := -0.2
const GOODWILL_CUT_FRIENDLY := 0.2

## What the next recorded command must say, stated by a drive just before it presses (see `_expect`).
var _expectation: Dictionary = {}

func _expect(expectation: Dictionary) -> void:
	_expectation = expectation

func _take_expectation() -> Dictionary:
	var taken := _expectation
	_expectation = {}
	return taken

func _drive_diplomacy() -> void:
	# The drives before this one leave optimistic assignments on the band (the role sweep puts every
	# idle worker on a role): start from the band the wire describes, as the trade drive does.
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	_hud._selection.clear()
	_push_diplomacy_world()
	await _settle()
	await _drive_dealing_answers()
	await _drive_gift_setting()
	await _drive_trade_offer()
	await _drive_trade_propose()
	await _drive_scout_pack()
	await _drive_treaties_and_hospitality()

## The world as the wire describes it: three peoples, a standing link to the tie's band, a treaty in
## force with the first people, and seven pending dealings addressed to the band.
func _push_diplomacy_world() -> void:
	FactionNames.update([{"faction": FACTION, "name": "Ashfolk"},
		{"faction": FOREIGN_FACTION, "name": "Brackfolk"}, {"faction": ENVOY_FACTION, "name": "Thornfolk"}])
	_hud.update_treaties({
		"treaties": [{"other_faction": FOREIGN_FACTION, "formed_turn": 5, "terms": {
			"road_rights": true, "hospitality": true, "bundles": []}}],
		"standing_links": [{"viewer_band": BAND_ID, "other_band": DESTINATION_ID,
			"other_faction": FOREIGN_FACTION}],
		"treaty_peoples": [FOREIGN_FACTION, ENVOY_FACTION]})
	_hud.update_goodwill({"known": [], "own": [], "cuts": {
		"wary_below": GOODWILL_CUT_WARY, "friendly_above": GOODWILL_CUT_FRIENDLY}})
	_hud.update_dealings(_dealing_fixtures())
	_hud.update_faction_policies([{"faction": FACTION, "hospitality": true, "accept_own_gifts": true,
		"hospitality_overrides": [{"other_faction": ENVOY_FACTION, "open": false}]}])

func _goods(food: float = 0.0, flint: float = 0.0) -> Dictionary:
	var materials: Array = []
	if flint > 0.0:
		materials.append({"material_id": "flint", "amount": flint, "readings": [], "variety_name": ""})
	return {"food": food, "fodder": 0.0, "materials": materials}

func _dealing(id: int, kind: String, faction: int, band_id: int, sent: Dictionary, asked: Dictionary,
		treaty: Dictionary = {}) -> Dictionary:
	return {
		"id": id, "kind": kind,
		"sender_faction": faction, "sender_band": band_id,
		"receiver_faction": FACTION, "receiver_band": BAND_ID,
		"goods_sent": sent, "goods_asked": asked, "turns_left": 1,
		"shipper_band": band_id if kind != HudDealingsVocab.KIND_OFFER else 0,
		"party_workers": 2,
		"treaty": treaty if not treaty.is_empty() else {"road_rights": false, "hospitality": false, "bundles": []},
		"carrier": HudDealingsVocab.CARRIER_ENVOY if not treaty.is_empty() else "",
	}

func _dealing_fixtures() -> Array:
	var proposal_sent := _goods(0.0, PROPOSAL_FLINT)
	var proposal_asked := _goods(PROPOSAL_FOOD)
	return [
		_dealing(DEALING_OFFER, HudDealingsVocab.KIND_OFFER, FOREIGN_FACTION, DESTINATION_ID,
			_goods(OFFER_FOOD), _goods()),
		_dealing(DEALING_REFUSED, HudDealingsVocab.KIND_PROPOSAL, ENVOY_FACTION, ENVOY_BAND_ID,
			proposal_sent, proposal_asked),
		_dealing(DEALING_ACCEPTED, HudDealingsVocab.KIND_PROPOSAL, ENVOY_FACTION, ENVOY_BAND_ID,
			proposal_sent, proposal_asked),
		_dealing(DEALING_COUNTERED, HudDealingsVocab.KIND_PROPOSAL, ENVOY_FACTION, ENVOY_BAND_ID,
			proposal_sent, proposal_asked),
		_dealing(DEALING_TREATY, HudDealingsVocab.KIND_TREATY_PROPOSAL, ENVOY_FACTION, ENVOY_BAND_ID,
			_goods(), _goods(), {"road_rights": true, "hospitality": false, "bundles": [{
				"sent": proposal_sent, "returned": proposal_asked}]}),
		# A reply: our cargo (`sent`) and the return the other band named (`asked`).
		_dealing(DEALING_REPLY_TAKEN, HudDealingsVocab.KIND_REPLY, FOREIGN_FACTION, DESTINATION_ID,
			_goods(OFFER_FOOD), proposal_sent),
		_dealing(DEALING_REPLY_WALKED, HudDealingsVocab.KIND_REPLY, FOREIGN_FACTION, DESTINATION_ID,
			_goods(OFFER_FOOD), proposal_sent),
	]

## The band's page on a given tab, rendered.
func _show_tab(tab: StringName) -> void:
	var band: Dictionary = _hud._band_labor.panel_band().duplicate(true)
	var tile := SourceForecast.band_tile(band)
	band["tile_info"] = {"x": tile.x, "y": tile.y, "visibility_state": "active"}
	_panel.set_active_tab(tab)
	_hud.show_unit_selection(band)
	if _on_tribe_page:
		_hud._bandpanel.render_tribe(GUARD_TRIBE)

## Every node under `root` carrying `meta`, in tree order.
func _all_with_meta(root: Node, meta: StringName) -> Array:
	var found: Array = []
	if root.has_meta(meta):
		found.append(root)
	for child in root.get_children():
		found.append_array(_all_with_meta(child, meta))
	return found

## The button of one pending dealing's strip, by the dealing's id and the answer it makes.
func _dealing_action(dealing_id: int, answer: String) -> Button:
	for row in _all_with_meta(_panel, HudDealingsVocab.ROW_META):
		if int(row.get_meta(HudDealingsVocab.ROW_META)) != dealing_id:
			continue
		for link in _all_with_meta(row, HudDealingsVocab.ACTION_META):
			if link is Button and String(link.get_meta(HudDealingsVocab.ACTION_META)) == answer:
				return link as Button
	return null

func _press_dealing_action(dealing_id: int, answer: String) -> void:
	var button := _dealing_action(dealing_id, answer)
	if button == null or button.disabled:
		_fail("diplomacy: dealing %d has no live `%s` control" % [dealing_id, answer])
		return
	button.pressed.emit()

## The answer sheet's own commit button (its `SHEET_ACTION_META`).
func _press_sheet_action(where: String) -> void:
	var buttons := _all_with_meta(_hud.allocation_panel, HudDealingsVocab.SHEET_ACTION_META)
	if buttons.size() != 1 or (buttons[0] as Button).disabled:
		_fail("diplomacy: the %s has %d live commit control(s), want exactly one" % [where, buttons.size()])
		return
	(buttons[0] as Button).pressed.emit()

## `Add a good` on the Nth leg editor of the open sheet, by the good's key.
func _add_good(editor_index: int, key: String) -> void:
	var menus := _all_with_meta(_hud.allocation_panel, HudDealingsVocab.LEG_ADD_META)
	if editor_index >= menus.size():
		_fail("diplomacy: the sheet has %d leg editor(s), not %d" % [menus.size(), editor_index + 1])
		return
	var popup := (menus[editor_index] as MenuButton).get_popup()
	var wanted := HudDealingsVocab.leg_label(key)
	for index in popup.item_count:
		if popup.get_item_text(index) == wanted:
			popup.id_pressed.emit(popup.get_item_id(index))
			return
	_fail("diplomacy: `Add a good` offers no `%s`" % wanted)

## Tick a checkbox on the open sheet by its face.
func _tick(text: String) -> void:
	var box := _checkbox_named(_hud.allocation_panel, text)
	if box == null:
		_fail("diplomacy: the sheet has no `%s` checkbox" % text)
		return
	box.button_pressed = true

func _checkbox_named(root: Node, text: String) -> CheckBox:
	if root is CheckBox and (root as CheckBox).text == text:
		return root as CheckBox
	for child in root.get_children():
		var found := _checkbox_named(child, text)
		if found != null:
			return found
	return null

## The first confirmation dialog parented on the HUD.
func _confirm_dialog() -> ConfirmationDialog:
	for child in _hud.get_children():
		if child is ConfirmationDialog and not (child as ConfirmationDialog).is_queued_for_deletion():
			return child as ConfirmationDialog
	return null

func _confirm_pending(where: String) -> void:
	var dialog := _confirm_dialog()
	if dialog == null:
		_fail("diplomacy: %s asked nothing, but it breaches a treaty and must confirm" % where)
		return
	dialog.confirmed.emit()
	dialog.queue_free()

func _drive_dealing_answers() -> void:
	_show_tab(BandCityPanel.ZONE_TRADE)
	await _settle()
	# A reply is taken or walked away from: a bare `accept` / `refuse`, no return and no sheet.
	_expect({"expected_dealing_id": DEALING_REPLY_TAKEN, "expected_reply": "accept"})
	_press_dealing_action(DEALING_REPLY_TAKEN, HudDealingsVocab.ANSWER_ACCEPT)
	await _settle()
	_expect({"expected_dealing_id": DEALING_REPLY_WALKED, "expected_reply": "refuse"})
	_press_dealing_action(DEALING_REPLY_WALKED, HudDealingsVocab.ANSWER_REFUSE)
	await _settle()
	# A refusal and a bare accept are one press each, no sheet.
	_expect({"expected_dealing_id": DEALING_REFUSED, "expected_reply": "refuse"})
	_press_dealing_action(DEALING_REFUSED, HudDealingsVocab.ANSWER_REFUSE)
	await _settle()
	_expect({"expected_dealing_id": DEALING_ACCEPTED, "expected_reply": "accept"})
	_press_dealing_action(DEALING_ACCEPTED, HudDealingsVocab.ANSWER_ACCEPT)
	await _settle()
	# An offer's accept opens the sheet and NAMES the return, drawn from the band's own larder.
	_press_dealing_action(DEALING_OFFER, HudDealingsVocab.ANSWER_ACCEPT)
	await _settle()
	await _load_whole_pile(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	_expect({"expected_dealing_id": DEALING_OFFER, "expected_reply": "accept"})
	_press_sheet_action("offer's answer sheet")
	await _settle()
	# A proposal's counter changes the legs.
	_show_tab(BandCityPanel.ZONE_TRADE)
	await _settle()
	_press_dealing_action(DEALING_COUNTERED, HudDealingsVocab.ANSWER_COUNTER)
	await _settle()
	_add_good(0, HudDealingsVocab.LEG_KEY_FOOD)
	await _settle()
	_expect({"expected_dealing_id": DEALING_COUNTERED, "expected_reply": "counter"})
	_press_sheet_action("trade counter sheet")
	await _settle()
	# A treaty proposal's counter keeps its terms and adds a bundle of its own. Treaty proposals wait on
	# the Peoples tab, beside the treaties in force.
	_show_tab(BandCityPanel.ZONE_PEOPLES)
	await _settle()
	_press_dealing_action(DEALING_TREATY, HudDealingsVocab.ANSWER_COUNTER)
	await _settle()
	var add := _find_meta_button(_hud.allocation_panel, HudDealingsVocab.TREATY_ADD_BUNDLE_META)
	if add == null:
		_fail("diplomacy: the treaty counter sheet offers no `Add agreed trade`")
		return
	add.pressed.emit()
	await _settle()
	_add_good(0, HudDealingsVocab.LEG_KEY_FOOD)
	await _settle()
	# The proposal's road rights ride the counter; its one bundle is kept; ours makes two.
	_expect({"expected_dealing_id": DEALING_TREATY, "expected_reply": "counter_terms",
		"expected_road_rights": true, "expected_hospitality": false, "expected_bundles": 2})
	_press_sheet_action("treaty counter sheet")
	await _settle()
	_hud.close_verb_form()
	await _settle()

## The standing answer to a gift from our own people, off and back on, through the tab's own checkbox.
func _drive_gift_setting() -> void:
	_show_tab(BandCityPanel.ZONE_TRADE)
	await _settle()
	var toggle := _find_meta_control_in(_panel, HudDealingsVocab.GIFT_TOGGLE_META) as CheckBox
	if toggle == null:
		_fail("diplomacy: the Trade tab carries no gift setting")
		return
	_expect({"expected_accept": false})
	toggle.button_pressed = false
	await _settle()
	_expect({"expected_accept": true})
	toggle.button_pressed = true
	await _settle()

## A shipment OFFERED rather than gifted: the sheet's mode row, then the same send.
func _drive_trade_offer() -> void:
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	_open_verb_sheet(HudComposeVocab.COMPOSE_MISSION_TRADE)
	await _settle()
	_press_choice(HudDealingsVocab.TRADE_MODE_OFFER, "mode", "trade sheet")
	await _settle()
	await _load_whole_pile(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	_hud.notify_targeting_click({"x": DESTINATION_LAST_SEEN_X, "y": DESTINATION_LAST_SEEN_Y})
	await _settle()
	_expect({"expected_offer": true})
	_press_meta_button(_sheet_root(), HudWidgets.SEND_TRADE_CONFIRM_META, "offer sheet")
	await _settle()

## A trade PROPOSED over the standing link: both legs named before any party walks.
func _drive_trade_propose() -> void:
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	_open_verb_sheet(HudComposeVocab.COMPOSE_MISSION_TRADE)
	await _settle()
	_hud.notify_targeting_click({"x": DESTINATION_LAST_SEEN_X, "y": DESTINATION_LAST_SEEN_Y})
	await _settle()
	_press_choice(HudDealingsVocab.TRADE_MODE_PROPOSE, "mode", "trade sheet")
	await _settle()
	await _load_whole_pile(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	_press_ask(HudDealingsVocab.LEG_KEY_MATERIAL_PREFIX + TRADE_HIDE_MATERIAL)
	await _settle()
	_expect({"destination_band_id": DESTINATION_ID, "destination_entity": DESTINATION_ENTITY})
	_press_meta_button(_sheet_root(), HudWidgets.SEND_TRADE_CONFIRM_META, "propose sheet")
	await _settle()

## A scouting party sent with a pack and an order for the first strangers it meets.
func _drive_scout_pack() -> void:
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	var band: Dictionary = _hud._band_labor.panel_band()
	_open_verb_sheet(HudComposeVocab.COMPOSE_MISSION_SCOUT)
	# The kit is composed off the job default, so the line carries its tail (see `_drive_send_expedition`).
	_hud._bandpanel._role_kit_ids[_hud._bandpanel._role_kit_key(band, KitRoster.JOB_EXPEDITION)] = \
		BandFx.KIT_ID_NONE
	_hud._bandpanel._send_expedition_count = PARTY_WORKERS
	_hud._bandpanel.rerender()
	await _settle()
	_press_choice(HudDealingsVocab.STRANGERS_GIVE, "strangers", "scout sheet")
	await _settle()
	await _load_whole_pile(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	_press_meta_button(_sheet_root(), HudWidgets.SEND_EXPEDITION_CONFIRM_META, "scout verb sheet")
	await _settle()
	_expect({"expected_strangers": HudDealingsVocab.STRANGERS_GIVE, "expected_pack_len": 1})
	_hud.notify_targeting_click({"x": TARGET_X, "y": TARGET_Y})
	await _settle()

## The tribe the guard's band joins for the Peoples strip.
const GUARD_TRIBE := 7
## While true `_show_tab` lands on the tribe's page, not the band's.
var _on_tribe_page := false

## The Peoples tab's verbs: a treaty proposed over the road, one carried by an envoy, ended, and the
## per-people hospitality flipped both ways (the closing one confirming, for it breaches a treaty).
func _drive_treaties_and_hospitality() -> void:
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)
	# The strip (propose, end, hospitality) is the tribe's page's: the band is a member of a tribe, and its page is up.
	var tribal := _band_fixture()
	tribal[HudTribeVocab.KEY_TRIBE_ID] = GUARD_TRIBE
	tribal[HudTribeVocab.KEY_TRIBE_NAME] = "Ashfell"
	_hud.update_band_alerts([tribal, _party_fixture()])
	_on_tribe_page = true
	_hud._bandpanel.render_tribe(GUARD_TRIBE)
	# ---- over the road to the first people ---------------------------------------------------------
	_show_tab(BandCityPanel.ZONE_PEOPLES)
	await _settle()
	_press_people_action(FOREIGN_FACTION, HudDealingsVocab.PEOPLE_ACTION_PROPOSE)
	await _settle()
	_tick(HudDealingsVocab.SHEET_TREATY_ROAD)
	await _settle()
	var add := _find_meta_button(_hud.allocation_panel, HudDealingsVocab.TREATY_ADD_BUNDLE_META)
	if add != null:
		add.pressed.emit()
		await _settle()
		_add_good(0, HudDealingsVocab.LEG_KEY_FOOD)
		await _settle()
	else:
		_fail("diplomacy: the treaty sheet offers no `Add agreed trade`")
	_expect({"destination_band_id": DESTINATION_ID, "destination_entity": DESTINATION_ENTITY,
		"expected_road_rights": true, "expected_hospitality": false, "expected_bundles": 1})
	_press_meta_button(_hud.allocation_panel, HudDealingsVocab.TREATY_SEND_META, "treaty sheet")
	await _settle()
	# ---- by an envoy to the people with no road -----------------------------------------------------
	_show_tab(BandCityPanel.ZONE_PEOPLES)
	await _settle()
	_press_people_action(ENVOY_FACTION, HudDealingsVocab.PEOPLE_ACTION_PROPOSE)
	await _settle()
	_tick(HudDealingsVocab.SHEET_TREATY_HOSPITALITY)
	await _settle()
	_expect({"destination_band_id": ENVOY_BAND_ID, "destination_entity": ENVOY_BAND_ENTITY,
		"expected_road_rights": false, "expected_hospitality": true, "expected_bundles": 0})
	_press_meta_button(_hud.allocation_panel, HudDealingsVocab.TREATY_SEND_META, "envoy sheet")
	await _settle()
	# ---- ending the treaty confirms, then sends ---------------------------------------------------
	_show_tab(BandCityPanel.ZONE_PEOPLES)
	await _settle()
	_press_people_action(FOREIGN_FACTION, HudDealingsVocab.PEOPLE_ACTION_END)
	await _settle()
	_expect({"expected_other_faction": FOREIGN_FACTION})
	_confirm_pending("End treaty")
	await _settle()
	# ---- hospitality toward a people we had turned away: one press, no question ---------------------------
	_expect({"expected_other_faction": ENVOY_FACTION, "expected_open": true})
	_press_people_action(ENVOY_FACTION, HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	await _settle()
	# ---- …and closing against the treaty that holds them open asks first -------------------------------
	_press_people_action(FOREIGN_FACTION, HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY)
	await _settle()
	_expect({"expected_other_faction": FOREIGN_FACTION, "expected_open": false})
	_confirm_pending("turning a people away under a hospitality treaty")
	await _settle()

## One action link of a people's strip, by the people and the action.
func _press_people_action(faction: int, action: String) -> void:
	for row in _all_with_meta(_panel, HudDealingsVocab.PEOPLE_ROW_META):
		if int(row.get_meta(HudDealingsVocab.PEOPLE_ROW_META)) != faction:
			continue
		for link in _all_with_meta(row, HudDealingsVocab.PEOPLE_ACTION_META):
			if link is Button and String(link.get_meta(HudDealingsVocab.PEOPLE_ACTION_META)) == action:
				if (link as Button).disabled:
					_fail("diplomacy: people %d's `%s` is disabled" % [faction, action])
					return
				(link as Button).pressed.emit()
				return
	_fail("diplomacy: no `%s` link on the row for people %d" % [action, faction])

# ---- Fixtures -----------------------------------------------------------------------------------

## The player band, in the shape `population_to_dict` emits. `entity` and `band_id` differ — see the
## header; that difference is the whole point of the fixture.
func _band_fixture() -> Dictionary:
	return {
		"id": "Band 1",
		"entity": BAND_ENTITY,
		"band_id": BAND_ID,
		"faction": FACTION,
		"size": BAND_SIZE,
		"pos": [BAND_X, BAND_Y],
		"current_x": BAND_X,
		"current_y": BAND_Y,
		"working_age": BAND_WORKING_AGE,
		"idle_workers": BAND_IDLE_WORKERS,
		# The age brackets, in WHOLE PEOPLE. `working_age` above IS the working one, so only the two
		# dependent brackets are stated and the elders are DERIVED — the three must sum to `size`,
		# which is what the sim guarantees on the wire.
		"children": BAND_CHILDREN,
		"elders": BAND_SIZE - BAND_WORKING_AGE - BAND_CHILDREN,
		"turns_of_food": 20.0,
		"morale": 0.8,
		# **THE LARDER IS A FRACTIONAL PILE, and that is the shipment drive's whole subject** — see
		# `TRADE_FOOD_HELD_TICKS`. Nothing else in this file reads the store.
		"stores": {HudConst.STORE_ITEM_PROVISIONS: _units(TRADE_FOOD_HELD_TICKS)},
		# **THE HAY LARDER IS NOT IN `stores`** - the wire publishes it as the cohort's own
		# `fodder_store`, a larder apart from the food one, and the two never convert.
		"fodder_store": _units(TRADE_FODDER_HELD_TICKS),
		# One pile of one material AT ONE RATING, the shape the sim's own store keeps.
		HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY: [_hide_batch_fixture()],
		# The two shipment pack levers, so the manifest the drive composes is one the meter passes and
		# the send button therefore exists to be pressed.
		"carry_per_worker": TRADE_PER_WORKER_CARRY,
		"carry_fodder_weight": TRADE_FODDER_CARRY_WEIGHT,
		"output_multiplier": 1.0,
		"work_range": BAND_WORK_RANGE,
		"max_expedition_party_size": MAX_PARTY,
		"band_move_tiles_per_turn": 1.0,
		"hunt_per_worker_provisions": 0.4,
		"labor_assignments": [],
	}

## The band's one material pile. Its rating is what makes it a BATCH rather than a quantity of `hide`,
## and the sheet's row key is built from it.
func _hide_batch_fixture() -> Dictionary:
	return {
		HudCraftingVocab.BATCH_MATERIAL_ID_KEY: TRADE_HIDE_MATERIAL,
		HudCraftingVocab.BATCH_AMOUNT_KEY: _units(TRADE_HIDE_HELD_TICKS),
		HudCraftingVocab.BATCH_READINGS_KEY: [{
			HudCraftingVocab.READING_AXIS_KEY: TRADE_HIDE_AXIS,
			HudCraftingVocab.READING_VALUE_KEY: TRADE_HIDE_AXIS_VALUE,
			HudCraftingVocab.READING_BAND_NAME_KEY: TRADE_HIDE_AXIS_BAND,
		}],
	}

## **THE BAND'S ONE LIVE TIE**, which is what the shipment form draws its destinations from. The
## ledger's own shape: two durable ids, a strength, and where the subject was last seen.
func _connection_fixtures() -> Array:
	return [{
		"observer_band_id": BAND_ID,
		"subject_band_id": DESTINATION_ID,
		"strength": TIE_STRENGTH_LIVE,
		"last_seen_x": DESTINATION_LAST_SEEN_X,
		"last_seen_y": DESTINATION_LAST_SEEN_Y,
		"last_seen_turn": DESTINATION_LAST_SEEN_TURN,
		"last_contact_turn": DESTINATION_LAST_SEEN_TURN,
		"first_contact_turn": DESTINATION_LAST_SEEN_TURN,
	}]

## A pile stated in the sim's fixed-point TICKS, as the wire's own decode would hand it to this client
## — `Scalar` over its scale, with the digit count read off `Main` rather than typed here, so the
## fixture and the formatter under test cannot disagree about the sim's precision.
func _units(ticks: int) -> float:
	return float(ticks) / pow(10.0, MAIN_SCRIPT.SIM_SCALAR_DECIMALS)

## A detached scouting party homed on the band above — the `recall_expedition` subject.
func _party_fixture() -> Dictionary:
	return {
		"id": "Hunters 1",
		"entity": PARTY_ENTITY,
		"band_id": PARTY_ID,
		"faction": FACTION,
		"size": PARTY_WORKERS,
		"current_x": BAND_X + 1,
		"current_y": BAND_Y,
		"turns_of_food": 8.0,
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": "outbound",
		"home_band_entity": BAND_ENTITY,
	}

func _herd_fixtures() -> Array:
	return [_near_herd_fixture(), _far_herd_fixture()]

## A herd INSIDE the band's apron — the local-hunt subject the quick-hunt shortcut assigns to.
func _near_herd_fixture() -> Dictionary:
	return {
		"id": NEAR_HERD_ID, "species": "Red Deer",
		"x": BAND_X + 1, "y": BAND_Y,
		"population": 90, "ecology_phase": "thriving", "huntable": true,
		"per_worker_yield": 0.5, "food_per_animal": FOOD_PER_ANIMAL,
		# The TERMS the client composes a ceiling from: `max(0, B - floor*K) x rate` at any floor
		# (`docs/plan_harvest_floor.md` §5). The retired per-stance table this replaced could only
		# answer four of them.
		"biomass": 90.0, "carrying_capacity": 100.0, "provisions_per_biomass": 0.0125,
	}

## A herd BEYOND the band's apron — so the herd drawer's compose posts a work party.
func _far_herd_fixture() -> Dictionary:
	return {
		"id": FAR_HERD_ID, "species": "Wild Boar",
		"x": FAR_HERD_X, "y": FAR_HERD_Y,
		"population": 140, "ecology_phase": "thriving", "huntable": true,
		"per_worker_yield": 0.8, "food_per_animal": FOOD_PER_ANIMAL,
		"biomass": 90.0, "carrying_capacity": 100.0,
		"provisions_per_biomass": 0.0075,
	}

# ---- Plumbing -----------------------------------------------------------------------------------

func _settle() -> void:
	for _i in SETTLE_FRAMES:
		await get_tree().process_frame

func _fail(message: String) -> void:
	_failures.append(message)
	push_error("command_guard: FAIL — %s" % message)
	printerr("command_guard: FAIL — %s" % message)

func _finish() -> void:
	if _failures.is_empty():
		print("command_guard: PASS — %d command(s) captured" % _emitted.size())
		get_tree().quit(0)
		return
	printerr("command_guard: FAILED with %d problem(s)" % _failures.size())
	get_tree().quit(1)
