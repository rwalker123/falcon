class_name SupplyController
extends RefCounted

## **LOGISTICS ON SCREEN: THE SUPPLY SHEET, THE STORES ROWS' ACTIONS AND THE ORB'S SUPPLY ROWS** (Logistics L1, #1075). One
## controller owns the cluster: it ingests the player's bands each snapshot (`refresh`), builds the turn orb's SUPPLY half of the
## attention registry (a chiefless band that is short of something; a chief's open ask that nobody filled), opens and refreshes the
## `SupplySheet`, and is the ONLY emitter of the four logistics verbs -- `supply_move`, `supply_fill`, `supply_not_now`,
## `band_goal` -- as `command_requested` payloads that `HudLayer` relays and `Main.format_supply_command`
## renders. There is no optimistic write: the next snapshot carries the rows, the books and the asks.

const MODE_SUPPLY := SupplyPlan.MODE_SUPPLY
const MODE_SEND := SupplyPlan.MODE_SEND

## `{verb, faction, ...}`: see `Main.format_supply_command`.
signal command_requested(payload: Dictionary)
## The orb's Craft button: open the Production overlay on this band (`Hud` relays to `ProductionController.launch`).
signal craft_requested(band: Dictionary)

const VERB_MOVE := "supply_move"
const VERB_FILL := "supply_fill"
const VERB_NOT_NOW := "supply_not_now"
const VERB_GOAL := "band_goal"

## An orb action's `action` word.
const ACTION_SHEET := "sheet"
const ACTION_CRAFT := "craft"
const ACTION_NOT_NOW := "not_now"
const ACTION_GIVE := "give"

var _popover_host: Callable
var _orb: TurnOrbController = null
var _sheet: SupplySheet = null
## The store page (#1077), owned here because this controller is the one emitter of the logistics verbs.
var _store_sheet: StorePage = null
## The stage the store page is a work surface of (`HudStageVocab.ID_STORE`).
var _stage: StageController = null
var _bands: Array = []
var _turn := 0
var _names: Dictionary = {}
## `{item_id: {"one", "many"}}`: the counted nouns ("Short 1 spear", "Short 2 spears").
var _count_names: Dictionary = {}

## `popover_host`: a Callable returning the Control the sheet is parented into (`HudLayer.popover_layer`).
func setup(popover_host: Callable, orb: TurnOrbController) -> void:
	_popover_host = popover_host
	_orb = orb
	if _orb != null:
		_orb.supply_action_requested.connect(on_orb_action)

func set_stage(stage: StageController) -> void:
	_stage = stage

func set_item_names(names: Dictionary) -> void:
	_names = names
	if _sheet != null:
		_sheet.set_names(names)
	if _store_sheet != null:
		_store_sheet.set_names(names)

## The display names (`{item_id: name}`) the rosters publish.
func item_names() -> Dictionary:
	return _names

## The counted nouns (`{item_id: {"one", "many"}}`) the Stores hovers speak in.
func count_names() -> Dictionary:
	return _count_names

func set_item_count_names(count_names: Dictionary) -> void:
	_count_names = count_names
	if _sheet != null:
		_sheet.set_count_names(count_names)
	if _store_sheet != null:
		_store_sheet.set_count_names(count_names)

## One snapshot: the player's own bands (no parties) and the turn.
func refresh(player_bands: Array, turn: int) -> void:
	_bands = player_bands
	_turn = turn
	if _sheet != null and _sheet.is_open():
		_sheet.refresh(_bands)
	if _store_sheet != null and _store_sheet.is_open():
		var held := _store_sheet.view()
		var view := store_view(int(held.get("x", -1)), int(held.get("y", -1)), String(held.get("branch", "")))
		# The page belongs to its store: it follows each snapshot (in front or held behind another tab) and leaves when the store is gone.
		if view.is_empty():
			close_store_page()
		else:
			_store_sheet.refresh(view)
			_retitle(view)
	if _orb != null:
		_orb.set_supply_attention(attention_rows())

func _faction_of(band: Dictionary) -> int:
	return int(band.get("faction", HudConst.PLAYER_FACTION_ID))

func band_by_id(band_id: int) -> Dictionary:
	for band in _bands:
		if int((band as Dictionary).get("band_id", -1)) == band_id:
			return band as Dictionary
	return {}

## A band's display name by durable id (`HudFormat.band_name_for_id` over the bands this controller holds).
func band_name_of(band_id: int) -> String:
	return HudFormat.band_name_for_id(_bands, band_id)

# ---- The sheet -----------------------------------------------------------------------------------------------

## The Supply sheet (a modal over the stage): Esc closes it through the one claimant (`Main.ESC_SUPPLY_SHEET`). The store page is on
## the stage and leaves by the stage's Back, so it is not this.
func is_sheet_open() -> bool:
	return _sheet != null and _sheet.visible

## The Supply sheet only (Esc): the store page below it stays.
func close_supply_sheet() -> void:
	if _sheet != null:
		_sheet.close()

## Both: the Supply sheet and the store page.
func close_sheet() -> void:
	close_supply_sheet()
	close_store_page()

## Take the store page off the stage; its closer puts it away. The same state whichever route closed it.
func close_store_page() -> void:
	if _store_sheet == null:
		return
	if _stage != null and _stage.is_open(HudStageVocab.ID_STORE):
		_stage.close(HudStageVocab.ID_STORE)
	else:
		_store_sheet.put_away()

func sheet() -> SupplySheet:
	if _sheet == null:
		_sheet = SupplySheet.new()
		_sheet.set_names(_names)
		_sheet.set_count_names(_count_names)
		_sheet.move_requested.connect(_on_sheet_move)
		var host: Node = _popover_host.call() if _popover_host.is_valid() else null
		if host != null:
			host.add_child(_sheet)
	return _sheet

func open_sheet(band: Dictionary, mode: String, good: String, store_focus: String = "") -> void:
	sheet().open(int(band.get("band_id", -1)), mode, good, _bands, store_focus)

## `Callable(subject, ref) -> {improvement, distance, kind}`: how the sheet reads an open store (the HUD answers from the frame).
func set_store_reader(reader: Callable) -> void:
	SupplyPlan.store_reader = reader

## **FETCH**: the Supply sheet on the store at (x, y, branch), for `band`, listing everything that store holds, a good the band has never held included.
## A band that does not list the store in its `open_stores`, or finds nothing there, opens nothing.
func open_fetch(band: Dictionary, x: int, y: int, branch: String) -> void:
	var key := SupplyPlan.store_key({"x": x, "y": y, "branch": branch})
	var goods := SupplyPlan.fetchable_goods(band, key)
	if goods.is_empty():
		return
	open_sheet(band, MODE_SUPPLY, String((goods[0] as Dictionary).get("good", "")), key)

## Can `band` fetch from the store at (x, y, branch)? The tile card's Fetch button shows on this.
func can_fetch(band: Dictionary, x: int, y: int, branch: String) -> bool:
	return SupplyPlan.can_fetch_from(band, x, y, branch)

# ---- The store page -----------------------------------------------------------------------------

func store_sheet() -> StorePage:
	if _store_sheet == null:
		_store_sheet = StorePage.new()
		_store_sheet.set_names(_names)
		_store_sheet.set_count_names(_count_names)
		_store_sheet.goal_requested.connect(_on_store_goal)
		_store_sheet.close_requested.connect(close_store_page)
		_store_sheet.rebuilt.connect(func() -> void:
			if _stage != null:
				_stage.refit_surface(HudStageVocab.ID_STORE))
	return _store_sheet

## `Callable(x, y, branch) -> Dictionary`: what the page draws about a tile improvement of ours that stands, is being built or is falling
## in (`DrawerComposeController.store_page_extras`: title, owner and workers lines, the chip, the footer's commands), `{}` for a tile with
## nothing the page is for.
var page_reader: Callable = Callable()

## What the store page draws for the improvement at (x, y, branch): the reader's lines and commands plus `{x, y, branch, owner, led,
## goals}` for the goals; `{}` when the frame has no such page. `led` is whether the tribe has a leader (the sim refuses a goal without
## one); the wire names the leader only by name, so it is read as a member band whose own leader is that name.
## The equipment items that bound a craft line (a loom, a tanning frame): the published `tool_item_id` of every material. No store takes
## one, so the page offers no goal for them.
var _bench_tools: Array = []

func set_bench_tools(materials: Variant) -> void:
	# A snapshot delta carries the catalogue only when it changed: an absent one leaves the roster as it was.
	if materials is Array and not (materials as Array).is_empty():
		_bench_tools = bench_tool_ids(materials)

static func bench_tool_ids(materials: Variant) -> Array:
	var ids: Array = []
	if materials is Array:
		for material in materials:
			var tool := String((material as Dictionary).get(HudCraftingVocab.MATERIAL_TOOL_ITEM_ID_KEY, "")) \
				if material is Dictionary else ""
			if tool != "" and not ids.has(tool):
				ids.append(tool)
	return ids

func store_view(x: int, y: int, branch: String) -> Dictionary:
	if not page_reader.is_valid():
		return {}
	var view: Dictionary = page_reader.call(x, y, branch)
	if view.is_empty():
		return {}
	var improvement: Dictionary = view.get("improvement", {})
	var tribe_id := int(improvement.get("owner_tribe", HudTribeVocab.NO_TRIBE))
	var owner := ""
	var led := false
	if is_tribe_store(improvement):
		for band_variant in _bands:
			var band: Dictionary = band_variant
			if int(band.get(HudTribeVocab.KEY_TRIBE_ID, HudTribeVocab.NO_TRIBE)) != tribe_id:
				continue
			if owner == "":
				owner = String(band.get(HudTribeVocab.KEY_TRIBE_NAME, ""))
			if _tribe_has_leader(band):
				led = true
	view.merge({"x": x, "y": y, "branch": branch, "owner": owner, "led": led, "bench_tools": _bench_tools,
		"goals": is_tribe_store(improvement)}, true)
	return view

## The tribe has a leader, acting or settled: the member band carries a non-zero `tribe_leader_id`, the sim's own test for `store_goal`.
static func _tribe_has_leader(band: Dictionary) -> bool:
	return int(band.get(HudLeaderVocab.KEY_TRIBE_LEADER_ID, HudLeaderVocab.NO_LEADER)) != HudLeaderVocab.NO_LEADER

## A store of OUR tribe's: the sim publishes `has_owner_tribe` for the viewer's own people only, and a store carries a capacity.
static func is_tribe_store(improvement: Dictionary) -> bool:
	return bool(improvement.get("has_owner_tribe", false)) and float(improvement.get("store_capacity", 0.0)) > 0.0

func open_store_page(x: int, y: int, branch: String) -> void:
	var view := store_view(x, y, branch)
	if view.is_empty():
		return
	var page := store_sheet()
	page.open(view)
	if _stage != null:
		_stage.show_work(HudStageVocab.ID_STORE, page, _page_title(view), page.put_away)

## The tab's title: what the page is for, the kind word its own title leads with (`Storehouse`, `Drying pit`), without the count.
static func _page_title(view: Dictionary) -> String:
	var kind := String(view.get("kind", ""))
	return kind if kind != "" else HudStoresVocab.STORE_KIND_FALLBACK.capitalize()

func _retitle(view: Dictionary) -> void:
	if _stage != null:
		_stage.set_title(HudStageVocab.ID_STORE, _page_title(view))

## Re-read the open page from the frame (a choice on the page changed what it says).
func refresh_store_page() -> void:
	if _store_sheet != null and _store_sheet.is_open():
		var current := _store_sheet.view()
		_store_sheet.refresh(store_view(int(current.get("x", -1)), int(current.get("y", -1)), String(current.get("branch", ""))))

func _on_store_goal(good: String, value: int, clear: bool) -> void:
	var view := _store_sheet.view()
	send_store_goal(int(view.get("x", -1)), int(view.get("y", -1)), String(view.get("branch", "")), good, value, clear,
		String(view.get("kind", "")))

# ---- What a press on a Stores row does ------------------------------------------------------------------------

## `row_outcome`'s answers.
const OUTCOME_SUPPLY := "supply"
const OUTCOME_ORDER := "order"
const OUTCOME_CRAFT := "craft"
const OUTCOME_NOTHING := "nothing"

## **WHERE A PRESS ON A STORES ROW GOES**, in this order: a short row opens the Supply sheet (whether or not anybody can give); a row
## below its goal and not filling opens the chief's order for that good, else the Production overlay when the band can make it;
## else the Supply sheet when a band in reach can give the good; else nowhere. Pure: it reads the band, the own bands in reach.
static func row_outcome(band: Dictionary, good: String, bands: Array) -> String:
	var row := HudStoresVocab.row_of(band, good)
	if row.is_empty():
		return OUTCOME_NOTHING
	if HudStoresVocab.is_short(row):
		return OUTCOME_SUPPLY
	if HudStoresVocab.is_below_goal(row):
		if not HudOrdersVocab.order_of(band, HudStoresVocab.order_kind_of_good(good)).is_empty():
			return OUTCOME_ORDER
		if HudStoresVocab.is_kit(row) and HudCraftingVocab.can_make(band, good):
			return OUTCOME_CRAFT
	if SupplyPlan.has_giver(band, good, bands):
		return OUTCOME_SUPPLY
	return OUTCOME_NOTHING

## Does a press on this band's row for `good` go anywhere (the row draws its `›` and pointer only if so)?
func row_leads(band: Dictionary, good: String) -> bool:
	return row_outcome(band, good, _bands) != OUTCOME_NOTHING

## Carry out `row_outcome`. `open_order` is `BandOrdersController.open_sheet` (`band, kind`).
func open_row(band: Dictionary, good: String, open_order: Callable) -> void:
	match row_outcome(band, good, _bands):
		OUTCOME_SUPPLY:
			open_sheet(band, MODE_SUPPLY, good)
		OUTCOME_ORDER:
			open_order.call(band, HudStoresVocab.order_kind_of_good(good))
		OUTCOME_CRAFT:
			craft_requested.emit(band)

func _on_sheet_move(moves: Array) -> void:
	for move in moves:
		if (move as Dictionary).has(HudStoresVocab.KEY_STORE):
			send_fetch((move as Dictionary)[HudStoresVocab.KEY_STORE], int((move as Dictionary)["to"]),
				String((move as Dictionary)["good"]), int((move as Dictionary)["amount"]), String((move as Dictionary).get("kind", "")))
			continue
		send_move(int((move as Dictionary)["from"]), int((move as Dictionary)["to"]),
			String((move as Dictionary)["good"]), int((move as Dictionary)["amount"]))

# ---- Sends -----------------------------------------------------------------------------------------------------

func send_move(from_id: int, to_id: int, good: String, amount: int) -> void:
	command_requested.emit({"verb": VERB_MOVE, "faction": HudConst.PLAYER_FACTION_ID,
		"from": from_id, "to": to_id, "good": good, "amount": amount,
		HudStoresVocab.KEY_FROM_NAME: band_name_of(from_id), HudStoresVocab.KEY_TO_NAME: band_name_of(to_id),
		HudStoresVocab.KEY_GOOD_NAME: "%d %s" % [amount, HudStoresVocab.count_label(good, amount, _names, _count_names)]})

## `supply_move <f> store <x> <y> <branch> <to> <good> <amount>`: the receiver carries it. `store` is `{x, y, branch}`.
func send_fetch(store: Dictionary, to_id: int, good: String, amount: int, kind: String = "") -> void:
	var kind_words := kind.to_lower() if kind != "" else HudStoresVocab.STORE_KIND_FALLBACK
	command_requested.emit({"verb": VERB_MOVE, "faction": HudConst.PLAYER_FACTION_ID, HudStoresVocab.KEY_STORE: store,
		"to": to_id, "good": good, "amount": amount, HudStoresVocab.KEY_FROM_NAME: kind_words,
		HudStoresVocab.KEY_TO_NAME: band_name_of(to_id),
		HudStoresVocab.KEY_GOOD_NAME: "%d %s" % [amount, HudStoresVocab.count_label(good, amount, _names, _count_names)]})

## `store_goal <f> <x> <y> <branch> <good> <n|clear>`: a tribe store's goal for one good.
func send_store_goal(x: int, y: int, branch: String, good: String, value: int, clear: bool, kind: String = "") -> void:
	command_requested.emit({"verb": HudStoresVocab.STORE_GOAL_VERB, "faction": HudConst.PLAYER_FACTION_ID,
		"x": x, "y": y, "branch": branch, "good": good, HudStoresVocab.KEY_GOAL_VALUE: value, HudStoresVocab.KEY_GOAL_CLEAR: clear,
		HudStoresVocab.KEY_BAND_NAME: kind if kind != "" else HudStoresVocab.STORE_GOAL_FALLBACK_NAME,
		HudStoresVocab.KEY_GOOD_NAME: _plural_name(good)})

func send_fill(to_id: int, good: String = "") -> void:
	command_requested.emit({"verb": VERB_FILL, "faction": HudConst.PLAYER_FACTION_ID, "to": to_id,
		"good": good, HudStoresVocab.KEY_TO_NAME: band_name_of(to_id),
		HudStoresVocab.KEY_GOOD_NAME: _plural_name(good)})

func send_not_now(asker_id: int, good: String) -> void:
	command_requested.emit({"verb": VERB_NOT_NOW, "faction": HudConst.PLAYER_FACTION_ID, "asker": asker_id,
		"good": good, HudStoresVocab.KEY_TO_NAME: band_name_of(asker_id),
		HudStoresVocab.KEY_GOOD_NAME: _plural_name(good)})

## `band_goal <faction> <band> <good> <value>`: turns for food and fodder, units otherwise.
func send_goal(band: Dictionary, good: String, value: int) -> void:
	command_requested.emit({"verb": VERB_GOAL, "faction": _faction_of(band),
		"band": int(band.get("band_id", -1)), "good": good, "value": value,
		HudStoresVocab.KEY_BAND_NAME: HudFormat.band_name(band), HudStoresVocab.KEY_GOOD_NAME: _plural_name(good)})

## The good as an uncounted mention ("spears"): what the event dock's sentence names.
func _plural_name(good: String) -> String:
	return HudStoresVocab.many_label(good, _names, _count_names)

# ---- The chip on a Stores row -----------------------------------------------------------------------------------

## `[{good, text, tip}]`: what landed on or left this band this turn by a local delivery, per good.
func moved_this_turn(band: Dictionary, store_kind: Callable = Callable()) -> Array:
	var net := {}
	var who := {}
	for crossing_variant in band.get(HudTradeVocab.CROSSINGS_KEY, []) as Array:
		var crossing: Dictionary = crossing_variant
		var cause := int(crossing.get("cause", -1))
		if cause == HudStoresVocab.CAUSE_INTO_STORE or cause == HudStoresVocab.CAUSE_FROM_STORE:
			_note_store_crossing(crossing, cause, store_kind, net, who)
			continue
		if cause != HudStoresVocab.CAUSE_DELIVERED:
			continue
		var commodity := String(crossing.get("commodity", ""))
		# A crossing's commodity is the wire's good id (`provisions` for the larder), the same one the store rows carry.
		var good := commodity
		var incoming := int(crossing.get("direction", 0)) == HudTradeVocab.DIRECTION_IN
		var amount := int(roundf(float(crossing.get("amount", 0.0))))
		if amount <= 0:
			continue
		net[good] = int(net.get(good, 0)) + (amount if incoming else -amount)
		var other_id := int(crossing.get("counterparty_band_id", -1))
		var other_name := String(crossing.get("counterparty_name", ""))
		if other_name == "" and not band_by_id(other_id).is_empty():
			other_name = HudFormat.band_name(band_by_id(other_id))
		var line := (HudStoresVocab.MOVED_IN_FORMAT if incoming else HudStoresVocab.MOVED_OUT_FORMAT) % [amount, other_name]
		if not who.has(good):
			who[good] = []
		(who[good] as Array).append(line)
	var out: Array = []
	for good in net:
		var total := int(net[good])
		if total == 0:
			continue
		out.append({"good": good, "text": ("+%d" % total) if total > 0 else "−%d" % -total,
			"tip": ", ".join(PackedStringArray(who[good]))})
	return out

## A crossing through a store: goods put in lower the good's net, goods taken out raise it, and the line names the store's kind
## (`Put in a storehouse`) where `store_kind(x, y)` can look the tile up.
func _note_store_crossing(crossing: Dictionary, cause: int, store_kind: Callable, net: Dictionary, who: Dictionary) -> void:
	var amount := int(roundf(float(crossing.get("amount", 0.0))))
	if amount <= 0:
		return
	var good := String(crossing.get("commodity", ""))
	var kind := ""
	if bool(crossing.get("has_store", false)) and store_kind.is_valid():
		kind = String(store_kind.call(int(crossing.get("store_x", -1)), int(crossing.get("store_y", -1)))).to_lower()
	if kind == "":
		kind = HudStoresVocab.STORE_KIND_FALLBACK
	var into := cause == HudStoresVocab.CAUSE_INTO_STORE
	net[good] = int(net.get(good, 0)) + (-amount if into else amount)
	var line := (HudStoresVocab.MOVED_INTO_STORE_FORMAT if into else HudStoresVocab.MOVED_FROM_STORE_FORMAT) % [amount, kind]
	if not who.has(good):
		who[good] = []
	(who[good] as Array).append(line)

# ---- The orb's half -----------------------------------------------------------------------------------------------

## The SUPPLY half of the attention registry: a row per chiefless band short of something, a row per leader band with an
## unsnoozed open ask. Every row is non-locating and carries a `supply` block the orb draws its buttons from.
func attention_rows() -> Array:
	var rows: Array = []
	for band_variant in _bands:
		var band: Dictionary = band_variant
		if HudOrdersVocab.has_leader(band):
			var ask_row := _ask_row(band)
			if not ask_row.is_empty():
				rows.append(ask_row)
			continue
		# A short good the band's own bench (or a neighbour's) is already making enough of is not worth the orb's breath;
		# a good whose order cannot go on (short of materials or a tool) stays, with the order's own reason.
		var short := HudStoresVocab.short_rows(HudStoresVocab.with_orders(band)).filter(
			func(r: Variant) -> bool: return HudStoresVocab.uncovered_short(r as Dictionary) > 0)
		if not short.is_empty():
			rows.append(_short_row(band, short))
	return rows

func _severity(row: Dictionary) -> String:
	return HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL if HudStoresVocab.is_hungry(row) \
		else HudAttentionVocab.ATTENTION_SEVERITY_WARN

## The orb's extra goods: `{texture, tip}` each, the good's art (null where it has none) and its name on the hover. The orb draws
## them without knowing what a supply is.
func _goods(rows: Array) -> Array:
	return rows.map(func(r: Variant) -> Dictionary:
		var good := String((r as Dictionary).get("good", ""))
		return {HudStoresVocab.ORB_GOOD_TEXTURE: ProductionWidgets.icon_for(good),
			HudStoresVocab.ORB_GOOD_TIP: HudStoresVocab.good_title(good, _names)})

func _short_row(band: Dictionary, short: Array) -> Dictionary:
	var worst := _headline(band, short)
	var name := HudFormat.band_name(band)
	var good := String(worst.get("good", ""))
	var label := HudStoresVocab.many_label(good, _names, _count_names)
	var runout := int(ceilf(float(worst.get("runout", 0.0))))
	var title := ""
	if good == HudStoresVocab.GOOD_FOOD and HudStoresVocab.is_hungry(worst):
		title = HudStoresVocab.ORB_HUNGRY_FORMAT % name
	elif HudStoresVocab.is_out(worst):
		title = HudStoresVocab.ORB_OUT_FORMAT % [name, label]
	elif HudStoresVocab.is_kit(worst) or float(worst.get("runout", HudStoresVocab.NO_RUNOUT)) < 0.0 \
			or HudStoresVocab.is_committed(worst):
		# A material its lined-up orders and builds still need reads `is short of`: `runout` counts the per-turn use alone.
		title = HudStoresVocab.ORB_KIT_SHORT_FORMAT % [name, label]
	else:
		title = HudStoresVocab.ORB_RUNS_OUT_FORMAT % [name, label, HudStoresVocab.turns_phrase(runout)]
	var band_id := int(band.get("band_id", -1))
	# The buttons act on the headline good when they can; else on the first other short good they can (and then name it).
	var craft_good := _first_short_good(short, good, func(g: String) -> bool: return HudCraftingVocab.can_make(band, g))
	var supply_good := _first_short_good(short, good, func(g: String) -> bool: return SupplyPlan.has_giver(band, g, _bands))
	var both := craft_good != "" and supply_good != ""
	var actions: Array = []
	if craft_good != "":
		actions.append(_action(_button_text(HudStoresVocab.ORB_CRAFT_BUTTON, HudStoresVocab.ORB_CRAFT_NAMED_FORMAT, craft_good, good),
			"ghost" if both else "primary", "", ACTION_CRAFT, {"band_id": band_id, "good": craft_good}))
	if supply_good != "":
		actions.append(_action(_button_text(HudStoresVocab.ORB_SUPPLY_BUTTON, HudStoresVocab.ORB_SUPPLY_NAMED_FORMAT, supply_good, good),
			"primary", "", ACTION_SHEET, {"band_id": band_id, "good": supply_good}))
	var short_count := HudStoresVocab.uncovered_short(worst)
	var detail := HudStoresVocab.ORB_SUB_FORMAT % [short_count, HudStoresVocab.count_label(good, short_count, _names, _count_names)]
	var blocked := String(worst.get(HudStoresVocab.KEY_ORDER_BLOCKED, ""))
	if blocked != "":
		# The bench's order cannot go on: its own reason is the better text.
		detail += HudStoresVocab.ORB_SUB_REASON_FORMAT % blocked
	elif actions.is_empty():
		var reason := HudCraftingVocab.make_reason(band, good)
		if reason != "":
			detail += HudStoresVocab.ORB_SUB_REASON_FORMAT % reason
	var others := short.filter(func(r: Variant) -> bool: return String((r as Dictionary).get("good", "")) != good)
	if not others.is_empty():
		detail += HudStoresVocab.ORB_SUB_MORE_FORMAT % others.size()
	return _row(HudStoresVocab.KIND_SHORT, _severity(worst), title, detail, {
		"goods": _goods(others), "actions": actions})

## **THE HEADLINE GOOD**, the one the buttons act on: hungry food always; else the most urgent short good that has an action (it
## can be made, or a neighbour can give it); else the most urgent as `short_less` orders them.
func _headline(band: Dictionary, short: Array) -> Dictionary:
	for row_variant in short:
		if HudStoresVocab.is_hungry(row_variant as Dictionary):
			return row_variant
	for row_variant in short:
		var good := String((row_variant as Dictionary).get("good", ""))
		if HudCraftingVocab.can_make(band, good) or SupplyPlan.has_giver(band, good, _bands):
			return row_variant
	return short[0]

## The headline good when `can_act` holds for it, else the first other short good it holds for, else "".
func _first_short_good(short: Array, headline: String, can_act: Callable) -> String:
	if can_act.call(headline):
		return headline
	for row_variant in short:
		var good := String((row_variant as Dictionary).get("good", ""))
		if good != headline and can_act.call(good):
			return good
	return ""

func _button_text(plain: String, named_format: String, acts_on: String, headline: String) -> String:
	if acts_on == headline:
		return plain
	return named_format % HudStoresVocab.many_label(acts_on, _names, _count_names)

## The asks the chief's OWN bench is not already making enough for (`HudCraftingVocab.bench_owed`, the chiefless row's reading):
## (food and fodder rows are never stamped, so they pass untouched) covered -> gone, partly -> the smaller `want` (so the title and the Give button offer the rest). Food and fodder are unchanged.
func _uncovered_asks(band: Dictionary, asks: Array) -> Array:
	var stamped := HudStoresVocab.with_orders(band)
	var out: Array = []
	for ask_variant in asks:
		var ask: Dictionary = (ask_variant as Dictionary).duplicate()
		var row := HudStoresVocab.row_of(stamped, String(ask.get("good", "")))
		if HudStoresVocab.ordered_of(row) > 0:
			ask["want"] = mini(int(ask.get("want", 0)), HudStoresVocab.uncovered_short(row))
		if int(ask["want"]) > 0:
			out.append(ask)
	return out

func _ask_row(band: Dictionary) -> Dictionary:
	var asks := _uncovered_asks(band, HudStoresVocab.live_asks(band, _turn))
	if asks.is_empty():
		return {}
	var first: Dictionary = asks[0]
	var good := String(first.get("good", ""))
	var label := HudStoresVocab.many_label(good, _names, _count_names)
	var want := int(first.get("want", 0))
	var title := (HudStoresVocab.ORB_ASK_ONE_FORMAT % [HudOrdersVocab.who_verb(band, HudStoresVocab.ORB_ASK_VERB), want, HudStoresVocab.count_label(good, want, _names, _count_names)]) if asks.size() == 1 \
		else HudStoresVocab.ORB_ASK_MANY_FORMAT % [HudOrdersVocab.who_verb(band, HudStoresVocab.ORB_ASK_VERB), asks.size()]
	var runout := float(first.get("runout", HudStoresVocab.NO_RUNOUT))
	var band_name := HudFormat.band_name(band)
	var detail := ""
	if int(first.get("urgency", HudStoresVocab.URGENCY_ROUTINE)) == HudStoresVocab.URGENCY_HUNGRY:
		detail = HudStoresVocab.ORB_ASK_SUB_HUNGRY_FORMAT % [band_name, label]
	elif HudStoresVocab.is_out(HudStoresVocab.row_of(band, good)):
		detail = HudStoresVocab.ORB_ASK_SUB_OUT_FORMAT % [band_name, label]
	elif runout >= 0.0 and not HudStoresVocab.is_committed(HudStoresVocab.row_of(band, good)):
		detail = HudStoresVocab.ORB_ASK_SUB_RUNOUT_FORMAT % [band_name, label, HudStoresVocab.turns_phrase(int(ceilf(runout)))]
	else:
		detail = HudStoresVocab.ORB_ASK_SUB_NO_RUNOUT_FORMAT % [band_name, label]
	var id := int(band.get("band_id", -1))
	var actions: Array = [
		_action(HudStoresVocab.ORB_NOT_NOW_BUTTON, "ghost", HudStoresVocab.ORB_NOT_NOW_TIP, ACTION_NOT_NOW,
			{"band_id": id, "goods": asks.map(func(a): return String((a as Dictionary).get("good", "")))}),
		_action(HudStoresVocab.ORB_CHOOSE_BUTTON, "ghost", "", ACTION_SHEET, {"band_id": id, "good": good}),
	]
	var source := give_source(band, first)
	if not source.is_empty():
		var amount := mini(int(first.get("want", 0)), int(source["give"]))
		actions.append(_action(HudStoresVocab.ORB_GIVE_FORMAT % String(source["name"]), "primary", "", ACTION_GIVE,
			{"band_id": id, "good": good, "giver_id": int(source["id"]), "amount": amount}))
	return _row(HudStoresVocab.KIND_ASK, _severity(first), title, detail, {"goods": _goods(asks.slice(1)), "actions": actions})

## The closest leaderless band in reach of `asker` that can give the ask: `{id, name, give}` or `{}`.
func give_source(asker: Dictionary, ask: Dictionary) -> Dictionary:
	var good := String(ask.get("good", ""))
	var urgency := int(ask.get("urgency", HudStoresVocab.URGENCY_ROUTINE))
	var best := {}
	var best_distance := -1
	for other_variant in _bands:
		var other: Dictionary = other_variant
		if HudOrdersVocab.has_leader(other):
			continue
		var id := int(other.get("band_id", -1))
		var distance := HudStoresVocab.distance_to(asker, id)
		if distance < 0:
			continue
		var give := HudStoresVocab.give_at(HudStoresVocab.row_of(other, good), urgency)
		if give <= 0:
			continue
		if best.is_empty() or distance < best_distance:
			best = {"id": id, "name": HudFormat.band_name(other), "give": give}
			best_distance = distance
	return best

func _action(label: String, variant: String, tip: String, action: String, payload: Dictionary) -> Dictionary:
	var full := payload.duplicate()
	full["action"] = action
	return {"label": label, "variant": variant, "tip": tip, "payload": full}

func _row(kind: String, severity: String, title: String, detail: String, supply: Dictionary) -> Dictionary:
	return {"kind": kind, "severity": severity, "label": title, "detail": detail,
		"x": HudAttentionVocab.ATTENTION_NON_LOCATING, "y": HudAttentionVocab.ATTENTION_NON_LOCATING,
		HudStoresVocab.ORB_SUPPLY_KEY: supply}

## An orb button was pressed (`TurnOrb.supply_action_requested`).
func on_orb_action(payload: Dictionary) -> void:
	match String(payload.get("action", "")):
		ACTION_SHEET:
			var band := band_by_id(int(payload.get("band_id", -1)))
			if not band.is_empty():
				open_sheet(band, MODE_SUPPLY, String(payload.get("good", "")))
		ACTION_CRAFT:
			var craft_band := band_by_id(int(payload.get("band_id", -1)))
			if not craft_band.is_empty():
				craft_requested.emit(craft_band)
		ACTION_NOT_NOW:
			for good in payload.get("goods", []) as Array:
				send_not_now(int(payload.get("band_id", -1)), String(good))
		ACTION_GIVE:
			send_move(int(payload["giver_id"]), int(payload["band_id"]), String(payload["good"]), int(payload["amount"]))
