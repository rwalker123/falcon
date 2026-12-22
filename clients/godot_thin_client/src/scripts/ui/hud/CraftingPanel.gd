extends AutoSizingPanel
class_name CraftingPanel

## **THE MATERIALS & CRAFTING PANEL** (`docs/plan_crafting_and_materials.md` §7) — where a band's raw
## materials live, what a kit costs to rebuild, and why a given kit cannot be built right now. Its own
## surface, launched from the Band/City panel header, with the band named by a picker.
##
## **IT RENDERS THE SIM'S ANSWER AND DERIVES NOTHING.** Every refusal (`CraftOffer.reason` +
## `severity`), every shortfall number, every grade and every life wording is resolved sim-side and
## reproduced VERBATIM here — that is the rule `snapshot.fbs` states in as many words, and the reason
## the reason is published at all: the derivation needs the band's batch readings, the tool that
## bounds a material, the recipe's grade seams and the item's wear quantum, and a client cannot join
## those correctly. A panel that re-derived *"cannot craft"* from `available` would also lose the one
## distinction the whole vocabulary exists for — **"Not needed yet" is a shrug and "Short 4.9 bone" is
## a problem**, and they are different strings with different severities precisely so they can read
## differently.
##
## **THIS PANEL ANSWERS "WHAT DOES IT COST TO REBUILD", SO IT CARRIES NO CONDITION READOUT.** How worn
## the gear is has one home and it is the Band panel's WORKFORCE role cards, which state the condition
## of the item behind each kit beside the role that kit sets. The ledger's four columns are Item ·
## Owned · Rebuild costs · action, and `EquipmentBatchState.life` is not among them: a second copy of
## condition here would be the same fact stated twice, in two places free to disagree.
##
## **ONE SHORT ROW PER ITEM, AND ITS RECIPES LIVE BEHIND A LINK.** The ledger groups the published
## `CraftOffer`s by `outputItemId` (a material recipe is its own row), so Spears is ONE row whether it
## is pointed with bone or knapped from stone. The row's cells describe the SUGGESTED offer — the one
## the sim marked, which is exactly one per row — and an item with more than one recipe carries an
## `N recipes` link under its name that opens a read-only popup comparing them. **Make on such a row
## opens a picker under it** rather than starting a build, because the recipe cannot be changed once
## the build starts; Make on a single-recipe row starts it straight away, as it always did. The
## sections are the three groups — `Kit` · `Bench tools` · `Materials` — and nothing sorts a row under
## a tier any more: a row carrying both a plain and a flint recipe has no one tier to be sorted under.
##
## **NO TIER WORD REACHES THE OWNED CELL AT ALL.** It states count and grade, nothing else: no
## `tier_id` (the schema has no `ownedNote`). Which tier the band
## holds is answered in the recipe popup's Owned column, on an item whose recipes make different tiers,
## and a recipe's own tier is named by its `recipeLabel` there and in the picker.
##
## **OWNERSHIP IS `count`, NEVER `remaining == 0`.** A batch that runs out of units is removed, so a
## worn-out item and one the band never made both read `remaining 0` — which is why the Owned cell is
## keyed off `count` and states the CONSEQUENCE of owning none (`Not made`, one wording for every
## group) rather than a step-down. Owning units reads **one line per GRADE**, because a band may hold one item at two and
## `×5 · excellent` would be a lie.
##
## **MAKE QUEUES AN ORDER; THE SIM STAFFS THE BENCH** (#873). Pressing Make emits `enqueue_requested` with a
## count of one (→ `bench_enqueue`) and recruits nobody: the sim works SEVERAL orders at once, staffing
## each from the band's idle hands, highest priority first, so the panel never proposes a crew and has no
## stepper for one. The bench well says how it stands (`R of M orders running · C crafters · S spare`)
## and every order is its own row: its name, a `Priority: …` link (`bench_priority_requested` →
## `bench_priority … order <i>`), its own `made/count` stepper (`order_count_changed` →
## `bench_order_count`), a `↑` (`order_raise_requested` → `bench_raise`, never on index 0) and a `✕`
## (`order_remove_requested` → `bench_remove`), the work strip's crew bar (at the tool · by hand · room),
## a progress bar and one sub line. **SUGGESTIONS open the main column** — the sim's ranked list of what the
## band's workers are going without, each with a Queue that enqueues its whole count. There is no Crafter
## role card on the Band panel.
##
## **THIS IS THE FREE-FLOATING CASE, hence `AutoSizingPanel`** (`.claude/rules/client/panel-framework.md`):
## the card is measured against the ROOM — the viewport MINUS every reserved edge strip, which is the
## rect the map and the HUD are already living in — rather than against a dock's remaining height, so
## `PanelCard` + `DockScrollFit` is the wrong half of the pair and would misbehave silently. Both axes
## are fitted explicitly because this node is a plain `Control` and no child minimum ever reaches it.
##
## **PROVENANCE IS DEFERRED AND MUST ARRIVE AS A POPOVER.** Where a batch came from and what it earns
## per turn is a second question; putting it on the rail row made the rail a wall of prose. When it
## lands it is a `DisclosureController`-style popover off the material row, never an inline expansion
## — `band-readouts.md` records that as a correctness rule, inline growth having sliced the rows
## beneath a `clip_contents` host once already.
##
## The words, the wire keys and the measured geometry live in `HudCraftingVocab`; the panel holds no
## const block of its own beyond the payload contract below.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

# --- the panel's OWN signals; `CraftingPanelController` connects and translates each -------------
## The ✕ was pressed.
signal closed
## A band was picked out of the dropdown, by entity.
signal band_selected(entity: int)
## The tribe's entry was picked out of the dropdown, by `tribe_id`.
signal tribe_selected(tribe_id: int)
## The fold beside the tribe's entry was pressed.
signal tribe_fold_toggled
## An arrow was pressed: -1 walks back, +1 walks forward.
signal cycle_requested(delta: int)
## Make (count 1) or a suggestion's Queue (its whole count) was pressed —
## `bench_enqueue <faction> <band> recipe <id> count <n>`.
signal enqueue_requested(recipe_id: String, count: int)
## A queued order's `− n +` moved — `bench_order_count <faction> <band> order <i> count <n>`. `order`
## is the order's index in the published `bench.orders`, 0 the head of the queue.
signal order_count_changed(order: int, count: int)
## An order's ✕ was pressed — `bench_remove <faction> <band> order <i>`. The well's ✕ is `order <worked>`. A
## drawn pile is lost, which is why every ✕'s tooltip says whether there is one.
signal order_remove_requested(order: int)
## An order's ↑ was pressed — `bench_raise <faction> <band> order <i>`, never index 0.
signal order_raise_requested(order: int)
## A rung of ONE ORDER's rank picker was pressed — `bench_priority <faction> <band> order <i>
## high|normal|low`; `order` is the order's index in `bench.orders`.
signal bench_priority_requested(order: int, level: String)
## The Auto switch was flipped - `bench_auto <faction> <band> on|off`. `on` is the state it is asking for.
signal bench_auto_requested(on: bool)
## The Skip link under a waiting auto order was pressed - `bench_auto_skip <faction> <band>`.
signal bench_auto_skip_requested
## A kit picker's Start was pressed — `bench_enqueue_kit <faction> <band> kit <id> kits <n> recipe <id> …`
## (#780). A kit order is a COUNT OF KITS: `recipe_ids` is one recipe per kit item, and the sim makes every
## item `kits` times over.
signal kit_enqueue_requested(kit_id: String, kits: int, recipe_ids: Array)
## A kit order's box ✕ — `bench_remove_kit <faction> <band> kit_order <id>`.
signal kit_remove_requested(kit_order: int)
## A kit order's box ↑ — `bench_raise_kit <faction> <band> kit_order <id>`.
signal kit_raise_requested(kit_order: int)

# ---- the render payload's keys (this panel's contract with its controller) ----------------------
const PAYLOAD_BAND := "band"
const PAYLOAD_BAND_LABEL := "band_label"
## 1-based, for the `n / N` count beside the arrows. The arrows and the dropdown are DEAD today —
## there is exactly one player band — and that is the shipped convention, not a bug.
const PAYLOAD_BAND_INDEX := "band_index"
const PAYLOAD_BAND_COUNT := "band_count"
## `true` while the picker lists a tribe (so the fold button shows) and whether its fold is open.
const PAYLOAD_TRIBE_FOLD := "tribe_fold"
const PAYLOAD_TRIBE_FOLD_OPEN := "tribe_fold_open"
## The member cohort dicts of the tribe whose entry is picked, in `tribe_member_names` order; empty while a
## band's own bench shows. When it is not empty the body is `CraftingTribeView`'s and the bench is not drawn.
const PAYLOAD_TRIBE_MEMBERS := "tribe_members"
## `[{label, entity}]`, in roster order.
const PAYLOAD_BAND_OPTIONS := "band_options"
const PAYLOAD_MATERIALS := "materials"
## The shared rating vocabulary, ascending — the rail reads only its two ENDS, to decide which chips
## read as a strength and which as a weakness.
const PAYLOAD_BAND_LEGEND := "band_legend"
const PAYLOAD_RECIPES := "recipes"
## The parsed `equipmentConfigJson` — the only place a bench tool's craft stats ride. `{}` until it arrives.
const PAYLOAD_EQUIPMENT_CONFIG := "equipment_config"
const PAYLOAD_CRAFT_KNOWLEDGE := "craft_knowledge"
## The band's spare hands — `HudBandLaborState.people_idle`, the idle figure the labor UI already tells the
## player — for the bench header's `S spare`.
const PAYLOAD_IDLE_WORKERS := "idle_workers"

var _card: PanelContainer = null
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
## The materials rail's padded host and the hairline beside it: hidden while a tribe's entry is picked,
## since the tribe has no bench and no rail of its own.
var _rail_host: Control = null
var _seam: Control = null
var _zones: BoxContainer = null
## The layout the current room asks for: the rail stacked over the ledger, and the ledger columns' scale.
var _stacked := false
var _col_scale := 1.0
## The width the Item column's text may take: the column's minimum when stacked, else what the room leaves it.
var _item_wrap_width := HudCraftingVocab.COLUMN_ITEM_MIN_WIDTH
var _header: HBoxContainer = null
var _rail: VBoxContainer = null
var _main: VBoxContainer = null
var _fit_pending: bool = false

## The last payload rendered, so a re-fit after a viewport change has something to measure.
var _payload: Dictionary = {}
## The HUD's one herd-naming rule (`HudLayer._herd_label_for_id`), injected by the controller: it answers a
## herd id with its species name, or the id itself when the herd is unknown.
var herd_label_for_id: Callable = Callable()

## "No scroll offset is waiting to be restored." A real offset is `>= 0`, so the sentinel has to sit
## outside that range rather than at the top of the ledger, which is a place a player can genuinely be.
const SCROLL_UNSET := -1
## The ledger's scroll offset, carried by `render` across its rebuild and re-applied by `refit` once
## the card's height is settled. See `render`.
var _pending_scroll: int = SCROLL_UNSET

## **WHICH GROUP HEADS ARE FOLDED, keyed by head name.** It is VIEW state and not snapshot state, so
## it does not breach `render(payload)`-is-the-whole-input: it has exactly the standing of the scroll
## offset above, which the panel already carries across a rebuild. Held by NAME rather than by index
## so it survives a band switch, whose ledger may hold a different set of heads — and so folding `Kit`
## on one band leaves it folded on the next, which is what a reader who has stopped looking at a group
## meant.
var _folded: Dictionary = {}

## "No row." A row key is an item id or a stock recipe's own key, never empty, so `""` is free.
const NO_ROW := ""

## **WHICH ROW'S RECIPE POPUP IS OPEN**, by row key — VIEW state with `_folded`'s standing, carried
## across the per-snapshot rebuild so a turn tick does not close a comparison the player is reading.
## The popup itself is ONE persistent `PopupPanel`: a Window cannot change the ledger's height, and it
## closes itself on a click outside it and on `Esc`, which is the whole of that behaviour for free.
var _popup_row: String = NO_ROW
var _recipes_popup: PopupPanel = null
var _recipes_popup_body: VBoxContainer = null
## The link the open popup hangs under. Rebuilt on every render, so it is re-captured by the row that
## draws it and the popup is re-anchored once the fit has settled.
var _popup_anchor: Control = null
## **THE CLICK THAT CLOSED THE POPUP MUST NOT REOPEN IT.** A press outside a popup closes it before the
## GUI pass sees the press — and if that press landed on the popup's own link, the link would then see
## an empty `_popup_row` and open it again, so a second click of the link could never close it. The
## frame and the row the popup last closed on are what tell that press apart from a fresh one.
var _popup_closed_frame: int = -1
var _popup_closed_row: String = NO_ROW

## **WHICH ROW'S MAKE PICKER IS OPEN, AND WHICH RECIPE IS CHOSEN IN IT.** One picker at a time. Dropped
## on a render whose row has disappeared or dropped to one recipe, and a chosen recipe that is no longer
## queueable falls back to the default rule (`_default_choice`).
var _picker_row: String = NO_ROW
var _picker_choice: String = ""
## **THE COUNT START SENDS, AND WHICH LIST THE PICKER HANGS UNDER.** A picker opened from a ledger row's
## Make queues `MAKE_ORDER_COUNT`; one opened from a suggestion's Queue queues that suggestion's whole
## count and is drawn under the SUGGESTION row rather than the ledger row — both are keyed by the item
## id, so `_picker_row` alone cannot say which surface asked.
var _picker_count: int = HudCraftingVocab.MAKE_ORDER_COUNT
var _picker_in_suggestions: bool = false

## **WHICH ORDER'S RANK PICKER IS SHOWING** (`HudCraftingVocab.NO_ORDER` = none). VIEW state with exactly the
## standing of `_folded` above and of the scroll offset: it is not on the wire, it survives the
## per-snapshot rebuild, and `render` is still the whole of this panel's data input. One picker at a time.
var _priority_order: int = HudCraftingVocab.NO_ORDER

## **THE KIT PICKER'S VIEW STATE (#780)** — which kit's picker is open (`NO_ROW` = none), how many kits
## the order is for (the player's own number, opening at one kit) and the recipe chosen per item. Exactly the standing of `_picker_row` / `_picker_choice`: it survives the
## per-snapshot rebuild, is checked against every payload, and closes with the card.
var _kit_picker: String = NO_ROW
var _kit_count: int = HudCraftingVocab.KIT_COUNT_MIN
var _kit_recipes: Dictionary = {}
## The kit orders whose box is unfolded, by kit order id. A fold is a preference of the moment, so it
## closes with the card like the pickers do.
var _kit_unfolded: Dictionary = {}

func _ready() -> void:
	super()
	name = "CraftingPanel"
	# The panel eats its own clicks and only its own: a press on the ledger must never also select
	# the hex behind it, and a press one pixel outside must still reach `MapView._unhandled_input`.
	mouse_filter = Control.MOUSE_FILTER_STOP
	target_width = HudCraftingVocab.PANEL_WIDTH
	min_height = HudCraftingVocab.PANEL_MIN_HEIGHT
	bottom_margin = HudCraftingVocab.VIEWPORT_MARGIN
	# `_place()` CENTRES this card in its room, so the height fit's ceiling is the room's whole height
	# and is taken off the room rect — the card is never moved in order to be measured. See `refit`.
	centred_in_room = true
	visible = false

	_card = PanelContainer.new()
	_card.name = "CraftingCard"
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)

	var column := VBoxContainer.new()
	column.name = "CraftingColumn"
	column.add_theme_constant_override("separation", 0)
	_card.add_child(column)

	_header = HBoxContainer.new()
	_header.name = "CraftingHeader"
	_header.add_theme_constant_override("separation", HudCraftingVocab.HEADER_SEPARATION)
	column.add_child(_header)

	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS)
	rule.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(rule)

	# ONE scroll around the whole body, and it is not a breach of the no-`ScrollContainer` rule the
	# Band panel keeps: that rule is about content whose height feeds back into a FIXED reservation.
	# This card is measured against the viewport, so its ceiling is real room — and a short window
	# genuinely can leave less of it than the ledger needs.
	_scroll = ScrollContainer.new()
	_scroll.name = "CraftingScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.name = "CraftingBody"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_body)

	var zones := BoxContainer.new()
	_zones = zones
	zones.name = "CraftingZones"
	zones.add_theme_constant_override("separation", 0)
	zones.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(zones)

	_rail = VBoxContainer.new()
	_rail.name = "MaterialsRail"
	_rail.custom_minimum_size = Vector2(HudCraftingVocab.RAIL_WIDTH, 0.0)
	_rail.size_flags_horizontal = Control.SIZE_FILL
	_rail.add_theme_constant_override("separation", 0)
	_rail_host = _wrap_padded(_rail, HudCraftingVocab.RAIL_PADDING_H, HudCraftingVocab.RAIL_PADDING_V)
	zones.add_child(_rail_host)

	var seam := Panel.new()
	_seam = seam
	seam.custom_minimum_size = Vector2(HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS, 0.0)
	seam.add_theme_stylebox_override("panel", HudStyle.hairline_stylebox())
	seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zones.add_child(seam)

	_main = VBoxContainer.new()
	_main.name = "BenchAndLedger"
	_main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_main.add_theme_constant_override("separation", HudCraftingVocab.SECTION_SEPARATION)
	var main_host := _wrap_padded(_main, HudCraftingVocab.MAIN_PADDING_H, HudCraftingVocab.MAIN_PADDING_V)
	main_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zones.add_child(main_host)

# ---- public API -------------------------------------------------------------

## Rebuild the whole panel against `payload` (see the `PAYLOAD_*` keys) and show it.
func render(payload: Dictionary) -> void:
	_payload = payload
	# **THE REBUILD MAY NOT COST THE PLAYER HIS PLACE IN THE LEDGER.** This is a rebuild rather than a
	# diff, and it runs on EVERY snapshot — so a player scrolled down to the bench tools would be thrown
	# back to the top of the table once a turn. The offset is carried across the rebuild instead of the
	# rebuild being skipped, because every turn tick genuinely changes the payload (the bench's
	# progress, an item's life) and a skip would do nothing on the frames that actually shake.
	_pending_scroll = _scroll.scroll_vertical if visible and _scroll != null else SCROLL_UNSET
	_apply_layout(_room().size.x)
	HudWidgets.clear_children(_header)
	HudWidgets.clear_children(_rail)
	HudWidgets.clear_children(_main)
	_popup_anchor = null
	_reconcile_recipe_view(payload)
	_build_header(payload)
	var tribe_members: Array = payload.get(PAYLOAD_TRIBE_MEMBERS, [])
	_rail_host.visible = tribe_members.is_empty()
	_seam.visible = tribe_members.is_empty()
	if not tribe_members.is_empty():
		_build_tribe_body(tribe_members)
	else:
		_build_rail(payload)
		_build_suggestions(payload)
		_build_bench(payload)
		_build_ledger(payload)
	# **VISIBLE BEFORE THE FIT, and that is load-bearing**: `Container._sort_children` early-returns
	# on a hidden subtree, so a card kept hidden until it had been measured would never lay its
	# content out and would measure the unwrapped lower bound forever.
	visible = true
	# …and on its FIRST mount it shows at its NOMINAL width, so the height read a frame from now is a
	# function of the width the content was actually laid out at. `fit_width(0, 0)` is the base class's
	# way of saying "apply the nominal": with no content measurement it can only resolve to
	# `target_width`. **A card that has already been fitted is left where it is** — it is at a perfectly
	# good width to lay content out at (the width the fit below will most likely settle on again), and
	# snapping it back to the nominal would draw one whole frame at a width the card is about to leave.
	if not has_fitted_width():
		fit_width(0.0, 0.0)
	refit()

func dismiss() -> void:
	visible = false
	_payload = {}
	# A card that is opened again is a fresh reading and opens at the top of the ledger, so nothing
	# survives the dismissal — least of all an offset into a table that has been torn down.
	_pending_scroll = SCROLL_UNSET
	# …and the rank picker is an EXPANSION rather than a preference, so it closes with the card. It is
	# deliberately unlike `_folded`, which survives a dismissal because a reader who has stopped looking
	# at a ledger group means it.
	_priority_order = HudCraftingVocab.NO_ORDER
	# …and so are an item's popup and its picker: both are transient readings of one ledger.
	_reset_picker()
	_reset_kit_picker()
	_kit_unfolded.clear()
	_close_recipes_popup()
	if _scroll != null:
		_scroll.scroll_vertical = 0
	HudWidgets.clear_children(_header)
	HudWidgets.clear_children(_rail)
	HudWidgets.clear_children(_main)

func is_open() -> bool:
	return visible

## The `PanelContainer` that DRAWS the card. A real Container, so its combined minimum is the honest
## measure of whether the card is holding its content or quietly growing out of itself.
func card() -> PanelContainer:
	return _card

## The recipes popup, or `null` before any link was ever pressed. It is a Window, so a search of the
## card's tree does not reach its content through `card()`.
func recipes_popup() -> PopupPanel:
	return _recipes_popup

## Re-fit to content and re-place. Coalesced across one frame: the content's height is a function of
## the card's width, so a measurement taken in the same frame the body was rebuilt reports the
## PREVIOUS content's wrapping.
func refit() -> void:
	if not visible or _fit_pending or _body == null:
		return
	_fit_pending = true
	await get_tree().process_frame
	_fit_pending = false
	if not visible or _body == null:
		return
	var room := _room()
	if _apply_layout(room.size.x) and not _payload.is_empty():
		render(_payload)
		return
	var chrome := HudStyle.card_stylebox().get_minimum_size()
	# **A STAGE SURFACE IS NEVER WIDER THAN THE STAGE**: the nominal width yields to a narrower room, and the ceiling is
	# the room itself (no floor at the nominal), so the content has to shrink to it rather than push the card out.
	target_width = minf(HudCraftingVocab.PANEL_WIDTH, room.size.x)
	max_width = room.size.x
	fit_width(_body.get_combined_minimum_size().x, chrome.x + _scroll_gutter())
	# **THE HEIGHT FIT'S CEILING IS THE WHOLE ROOM, AND THE CARD DOES NOT MOVE TO BE MEASURED.**
	# `centred_in_room` is how the base class is told so: this card is centred by `_place()` below, so
	# the room it may spend is the room's own height rather than the room beneath wherever it currently
	# sits. Fitting a centred card against the room BELOW it throws away everything above it —
	# measured, a ledger with room for every row was clamped to four of them by exactly the height its
	# own centring had put above it — and the older answer to that, parking the card at the top of the
	# room first, put it there for the whole frame this fit awaits.
	max_height = room.size.y
	fit_to_content(_body.get_combined_minimum_size().y + _header_height(), chrome.y, _scroll)
	# The offset `render` carried across its rebuild, restored now the fit has settled the card's height
	# and `fit_to_content` has decided whether the ledger scrolls at all. **Only into a ledger that
	# still scrolls** — a rebuild whose table now fits its room has nowhere left to be scrolled to, and
	# the fit has just said so by disabling the scroll and returning it to the top. A re-fit that
	# follows no rebuild has nothing pending and leaves the player's scroll where he left it.
	if _pending_scroll != SCROLL_UNSET and _scroll != null:
		if _scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			_scroll.scroll_vertical = _pending_scroll
		_pending_scroll = SCROLL_UNSET
	_place()
	# The popup hangs under a link this render rebuilt, so it is re-anchored now the card has settled.
	_sync_recipes_popup()

# ---- header -----------------------------------------------------------------

func _build_header(payload: Dictionary) -> void:
	var title := Label.new()
	title.text = HudCraftingVocab.PANEL_TITLE.to_upper()
	title.add_theme_font_size_override("font_size", HudCraftingVocab.TITLE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	# The title's leading `⚒` is the symbols family's `craft` art in the title's own ink; the glyph stays
	# in the vocabulary string and is the fallback if the art is missing.
	var craft_mark := SymbolSprites.symbol_rect(SymbolSprites.KEY_CRAFT,
		HudCraftingVocab.TITLE_FONT_SIZE, HudStyle.INK)
	if craft_mark != null:
		title.text = HudCraftingVocab.PANEL_TITLE.trim_prefix(HudCraftingVocab.LAUNCH_GLYPH).strip_edges().to_upper()
		var title_row := HBoxContainer.new()
		title_row.add_theme_constant_override("separation", SymbolSprites.MARK_GAP_PX)
		title_row.add_child(craft_mark)
		title_row.add_child(title)
		_header.add_child(title_row)
	else:
		_header.add_child(title)

	# The `Band:` field row — `HudWidgets.build_field_key` + `build_option_picker`, the same pair the
	# compose sheets' own `Band:` row mounts, flanked by the Band/City panel's `◀ n / N ▶` cycler.
	# They answer different questions: the arrows WALK the roster when sweeping every band for worn
	# kit, the dropdown JUMPS when you know which one you want.
	var field := HBoxContainer.new()
	field.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	field.add_child(HudWidgets.build_field_key(HudCraftingVocab.BAND_FIELD_KEY))

	var count := int(payload.get(PAYLOAD_BAND_COUNT, 0))
	var index := int(payload.get(PAYLOAD_BAND_INDEX, 0))
	var prev := _icon_button(HudCraftingVocab.CYCLE_PREV_GLYPH, HudCraftingVocab.CYCLE_PREV_TOOLTIP)
	prev.disabled = count <= 1
	prev.pressed.connect(func() -> void: cycle_requested.emit(-1))
	field.add_child(prev)

	var options: Array = payload.get(PAYLOAD_BAND_OPTIONS, [])
	var entries: Array = []
	var selected_option := HudWidgets.NO_ENTRY_SELECTED
	var showing_tribe := not (payload.get(PAYLOAD_TRIBE_MEMBERS, []) as Array).is_empty()
	var showing_entity := int((payload.get(PAYLOAD_BAND, {}) as Dictionary).get("entity", -1))
	for option_variant in options:
		if not (option_variant is Dictionary):
			continue
		var option: Dictionary = option_variant
		var entity := int(option.get("entity", -1))
		var tribe_id := int(option.get("tribe_id", HudTribeVocab.NO_TRIBE))
		var is_tribe := tribe_id != HudTribeVocab.NO_TRIBE
		if (is_tribe and showing_tribe and String(option.get("label", "")) == String(payload.get(PAYLOAD_BAND_LABEL, ""))) \
				or (not is_tribe and not showing_tribe and entity == showing_entity):
			selected_option = entries.size()
		entries.append({
			"label": String(option.get("label", "")),
			"indent": int(option.get("indent", 0)),
			"on_pick": (func() -> void: tribe_selected.emit(tribe_id)) if is_tribe \
				else (func() -> void: band_selected.emit(entity)),
		})
	var picker := HudWidgets.build_option_picker(entries, selected_option,
		String(payload.get(PAYLOAD_BAND_LABEL, "")), HudCraftingVocab.BAND_PICKER_TOOLTIP)
	for i in range(entries.size()):
		if int((entries[i] as Dictionary)["indent"]) > 0:
			picker.get_popup().set_item_indent(i, int((entries[i] as Dictionary)["indent"]))
	picker.size_flags_horizontal = Control.SIZE_FILL
	# Wide enough for the longest entry (a tribe's name is longer than a band's), measured off the font.
	var picker_font := picker.get_theme_font("font")
	var picker_font_size := picker.get_theme_font_size("font_size")
	var widest := 0.0
	for entry in entries:
		widest = maxf(widest, picker_font.get_string_size(String((entry as Dictionary)["label"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1.0, picker_font_size).x)
	picker.custom_minimum_size = Vector2(maxf(HudCraftingVocab.BAND_PICKER_MIN_WIDTH,
		widest + HudTribeVocab.PICKER_TEXT_PADDING), 0.0)
	field.add_child(picker)
	if bool(payload.get(PAYLOAD_TRIBE_FOLD, false)):
		var fold_open := bool(payload.get(PAYLOAD_TRIBE_FOLD_OPEN, false))
		field.add_child(TribePage.build_fold_button(fold_open,
			HudTribeVocab.PICKER_FOLD_OPEN_TIP if fold_open else HudTribeVocab.PICKER_FOLD_CLOSED_TIP,
			func() -> void: tribe_fold_toggled.emit()))

	var nxt := _icon_button(HudCraftingVocab.CYCLE_NEXT_GLYPH, HudCraftingVocab.CYCLE_NEXT_TOOLTIP)
	nxt.disabled = count <= 1
	nxt.pressed.connect(func() -> void: cycle_requested.emit(1))
	field.add_child(nxt)

	var count_label := Label.new()
	count_label.text = HudCraftingVocab.CYCLE_COUNT_FORMAT % [index, count]
	count_label.add_theme_font_size_override("font_size", HudCraftingVocab.CRAFT_TRACK_FONT_SIZE)
	count_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	field.add_child(count_label)
	_header.add_child(field)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(spacer)

	var close := _icon_button(HudCraftingVocab.CLOSE_GLYPH, HudCraftingVocab.CLOSE_TOOLTIP)
	close.pressed.connect(func() -> void: closed.emit())
	_header.add_child(close)

# ---- the tribe's entry ------------------------------------------------------

## **THE TRIBE HAS NO BENCH**: the body is `CraftingTribeView.build(members)` (#864) where that script exists,
## else one placeholder line. The view is loaded by path so this panel never depends on a script that may
## not be in the tree.
func _build_tribe_body(members: Array) -> void:
	var view: Control = null
	if ResourceLoader.exists(HudTribeVocab.CRAFTING_VIEW_PATH):
		var typed: Array[Dictionary] = []
		for member in members:
			typed.append(member as Dictionary)
		var script: Variant = load(HudTribeVocab.CRAFTING_VIEW_PATH)
		if script != null:
			view = script.build(typed) as Control
	if view != null:
		view.set_meta(HudTribeVocab.CRAFTING_TRIBE_VIEW_META, true)
		_main.add_child(view)
		return
	var is_city := not members.is_empty() and TribeRoster.is_ward(members[0])
	var line := HudWidgets.alloc_hint_label(
		HudTribeVocab.CITY_CRAFTING_NO_BENCH if is_city else HudTribeVocab.CRAFTING_NO_BENCH)
	line.set_meta(HudTribeVocab.CRAFTING_PLACEHOLDER_META, true)
	_main.add_child(line)

# ---- the materials rail -----------------------------------------------------

## **ONE GROUP PER MATERIAL, ONE ROW PER BATCH — and nothing else.** No provenance, no per-turn rate,
## and no catalogue of materials the world does not yet contain: a group appears because the band
## HOLDS some of that material, which is what "On hand" means.
func _build_rail(payload: Dictionary) -> void:
	_rail.add_child(_zone_head(HudCraftingVocab.RAIL_HEAD))
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var batches_by_material := _batches_by_material(band)
	var rendered := 0
	for material_variant in payload.get(PAYLOAD_MATERIALS, []):
		if not (material_variant is Dictionary):
			continue
		var material: Dictionary = material_variant
		var material_id := String(material.get(HudCraftingVocab.MATERIAL_ID_KEY, ""))
		var batches: Array = batches_by_material.get(material_id, [])
		if batches.is_empty():
			continue
		_rail.add_child(_build_material_group(material, batches, payload))
		rendered += 1
	if rendered == 0:
		var empty := Label.new()
		empty.text = HudCraftingVocab.RAIL_EMPTY
		empty.add_theme_font_size_override("font_size", HudCraftingVocab.CRAFT_TRACK_FONT_SIZE)
		empty.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		_rail.add_child(empty)
	var set_aside := _build_set_aside_line(band.get(HudCraftingVocab.BAND_BENCH_KEY, {}))
	if set_aside != null:
		_rail.add_child(set_aside)

## **`N set aside for the bench`** — what the bench's items in flight hold out of the piles above, one line
## among the rail rows; the per-material split rides its tooltip. Absent when nothing is set aside.
func _build_set_aside_line(bench: Dictionary) -> Control:
	var rows: Array = bench.get(HudCraftingVocab.BENCH_SET_ASIDE_KEY, [])
	var total := _drawn_total(rows)
	if total <= 0.0:
		return null
	var line := Label.new()
	line.text = HudCraftingVocab.RAIL_SET_ASIDE_FORMAT % _amount_text(total)
	line.add_theme_font_size_override("font_size", HudCraftingVocab.CRAFT_TRACK_FONT_SIZE)
	line.add_theme_color_override("font_color", HudStyle.INK_DIM)
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	line.tooltip_text = _drawn_clauses(rows)
	line.set_meta(HudCraftingVocab.RAIL_SET_ASIDE_META, total)
	return line

func _build_material_group(material: Dictionary, batches: Array, payload: Dictionary) -> Control:
	var group := VBoxContainer.new()
	group.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", HudCraftingVocab.RAIL_GROUP_PADDING_V)
	pad.add_theme_constant_override("margin_bottom", HudCraftingVocab.RAIL_GROUP_PADDING_V)
	pad.add_child(group)

	# **A MATERIAL HEADS THE GROUP AND ITS CRAFT RIDES THE HEADER.** Fibre → Weaving, Hide → Tanning,
	# Bone → Bone-working: the rail IS the track list, so there is no second surface to build and no
	# way for the two to disagree about what a material is.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	var name_label := Label.new()
	name_label.text = String(material.get(HudCraftingVocab.MATERIAL_ID_KEY, "")).capitalize().to_upper()
	name_label.add_theme_font_size_override("font_size", HudCraftingVocab.MATERIAL_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	head.add_child(name_label)
	var head_spacer := Control.new()
	head_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(head_spacer)
	var track := _craft_track_label(String(material.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")), payload)
	if track != null:
		head.add_child(track)
	group.add_child(head)

	for batch_variant in batches:
		if batch_variant is Dictionary:
			group.add_child(_build_batch_row(batch_variant, payload))
	return pad

## The craft's meter and how far along it is — `▰▰▱▱▱ Tanning · 41%`, or `· known` once it is learned.
## The denominator is the PUBLISHED `completion_threshold`, never a scale invented here, and the
## craft's name is the sim's own `display_name` — the client never maps a craft id to English.
func _craft_track_label(craft_id: String, payload: Dictionary) -> Label:
	if craft_id == "":
		return null
	var track := _craft_track_of(craft_id, payload)
	if track.is_empty():
		return null
	var threshold := float(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_THRESHOLD_KEY, 0.0))
	var progress := float(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_PROGRESS_KEY, 0.0))
	var known := bool(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_KNOWN_KEY, false))
	var fraction := clampf(progress / threshold, 0.0, 1.0) if threshold > 0.0 else 0.0
	if known:
		fraction = 1.0
	var label := Label.new()
	label.text = HudCraftingVocab.CRAFT_TRACK_FORMAT % [
		HudFormat.meter_bar(fraction * HudConst.PROGRESS_PERCENT_SCALE,
			HudCraftingVocab.CRAFT_TRACK_METER_CELLS),
		String(track.get(HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY, "")),
		HudCraftingVocab.CRAFT_TRACK_KNOWN if known
			else HudCraftingVocab.CRAFT_TRACK_PROGRESS_FORMAT % HudFormat.progress_percent(fraction),
	]
	label.add_theme_font_size_override("font_size", HudCraftingVocab.CRAFT_TRACK_FONT_SIZE)
	label.add_theme_color_override("font_color",
		HudStyle.SIGNAL if known else HudStyle.INK_FAINT)
	return label

## One BATCH: how much of it there is, and how each of the material's axes rates. **THE BAND RATES
## THE AXIS, NOT THE MATERIAL** — `tough: excellent · supple: poor` is a mammoth hide, excellent at
## being tough, which is right for a sled and wrong for cordage.
func _build_batch_row(batch: Dictionary, payload: Dictionary) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	var amount := Label.new()
	amount.text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(batch.get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
	amount.add_theme_font_size_override("font_size", HudCraftingVocab.BATCH_AMOUNT_FONT_SIZE)
	amount.add_theme_color_override("font_color", HudStyle.INK)
	amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(amount)

	var chips := HFlowContainer.new()
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for reading_variant in batch.get(HudCraftingVocab.BATCH_READINGS_KEY, []):
		if not (reading_variant is Dictionary):
			continue
		var reading: Dictionary = reading_variant
		var band_name := String(reading.get(HudCraftingVocab.READING_BAND_NAME_KEY, ""))
		var chip := _chip(HudCraftingVocab.CHARACTERISTIC_CHIP_FORMAT % [
			String(reading.get(HudCraftingVocab.READING_AXIS_KEY, "")), band_name],
			_band_name_color(band_name, payload), HudCraftingVocab.CHIP_FONT_SIZE)
		chips.add_child(chip)
	row.add_child(chips)
	return row

## Where a band name sits in the shared vocabulary decides how its chip reads: the TOP rung is a
## strength, the BOTTOM a weakness, everything between stays quiet. Both ends come from the published
## legend rather than from a cut point typed here — the sim owns those, and a client with its own
## would disagree with the word beside them.
func _band_name_color(band_name: String, payload: Dictionary) -> Color:
	var legend: Array = payload.get(PAYLOAD_BAND_LEGEND, [])
	if legend.is_empty() or band_name == "":
		return HudCraftingVocab.CHIP_NEUTRAL_COLOR
	var first := ""
	var last := ""
	if legend[0] is Dictionary:
		first = String((legend[0] as Dictionary).get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	if legend[legend.size() - 1] is Dictionary:
		last = String((legend[legend.size() - 1] as Dictionary).get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	if band_name == last:
		return HudCraftingVocab.CHIP_HIGH_COLOR
	if band_name == first:
		return HudCraftingVocab.CHIP_LOW_COLOR
	return HudCraftingVocab.CHIP_NEUTRAL_COLOR

# ---- the bench --------------------------------------------------------------

## **THE BENCH IS A QUEUE OF ORDERS THE SIM WORKS AT ONCE** (#873, `docs/plan_labor_at_scale.md` →
## "The bench: several orders at once"). The sim staffs every order each turn from the band's idle
## hands, highest priority first, so this panel never proposes a crew and has no stepper for one. The
## well says only how the bench stands (`R of M orders running · C crafters · S spare`); each order is
## its own row below it (`_build_queue`). An empty queue says so in as many words.
func _build_bench(payload: Dictionary) -> void:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var bench: Dictionary = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	var orders: Array = bench.get(HudCraftingVocab.BENCH_ORDERS_KEY, [])
	var auto_on := bool(bench.get(HudCraftingVocab.BENCH_AUTO_KEY, false))
	var wait_reason := String(bench.get(HudCraftingVocab.BENCH_AUTO_WAIT_REASON_KEY, ""))
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	section.add_child(_zone_head(HudCraftingVocab.BENCH_HEAD))

	var well := PanelContainer.new()
	well.add_theme_stylebox_override("panel", HudStyle.readout_stylebox())
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", HudCraftingVocab.HEADER_SEPARATION)
	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 0)
	var title := Label.new()
	title.add_theme_font_size_override("font_size", HudCraftingVocab.BENCH_TITLE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	words.add_child(title)
	if orders.is_empty():
		title.text = HudCraftingVocab.BENCH_IDLE_TITLE
		var sub := Label.new()
		sub.add_theme_font_size_override("font_size", HudCraftingVocab.BENCH_SUB_FONT_SIZE)
		sub.add_theme_color_override("font_color", HudStyle.INK_DIM)
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.custom_minimum_size = Vector2.ZERO
		# An idle bench with Auto on has nothing it will make.
		if auto_on:
			sub.text = HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason if wait_reason != "" \
				else HudCraftingVocab.AUTO_IDLE_SUB
		else:
			sub.text = HudCraftingVocab.BENCH_IDLE_SUB
		words.add_child(sub)
	else:
		title.text = _bench_header_line(orders, bench, payload)
		title.set_meta(HudCraftingVocab.BENCH_HEADER_META, true)
	top.add_child(words)
	# **THE AUTO SWITCH rides the header's trailing edge**, on an idle bench too: it is a standing
	# statement about the bench.
	top.add_child(_build_auto_switch(auto_on))
	well.add_child(top)
	section.add_child(well)
	if not orders.is_empty() and auto_on and wait_reason != "":
		var note := Label.new()
		note.text = HudCraftingVocab.AUTO_WAIT_FORMAT % wait_reason
		note.add_theme_font_size_override("font_size", HudCraftingVocab.BENCH_SUB_FONT_SIZE)
		note.add_theme_color_override("font_color", HudStyle.INK_DIM)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2.ZERO
		note.set_meta(HudCraftingVocab.AUTO_WAIT_NOTE_META, true)
		section.add_child(note)
	if not orders.is_empty():
		section.add_child(_build_queue(orders, bench, payload))
	_main.add_child(section)

## **`R of M orders running · C crafters · S spare`.** R counts the orders with anybody on them (at the
## tool or by hand), M every order, C is the sim's own crew total (`bench.workers`) and S the band's idle
## count the labor UI already shows (`PAYLOAD_IDLE_WORKERS`) — none of the four is derived from a rule of
## the panel's own.
func _bench_header_line(orders: Array, bench: Dictionary, payload: Dictionary) -> String:
	var running := 0
	for order_variant in orders:
		if order_variant is Dictionary and _order_crew(order_variant) > 0:
			running += 1
	var crafters := int(bench.get(HudCraftingVocab.BENCH_WORKERS_KEY, 0))
	var spare := int(payload.get(PAYLOAD_IDLE_WORKERS, 0))
	return HudCraftingVocab.BENCH_HEADER_FORMAT % [
		running, orders.size(),
		HudCraftingVocab.BENCH_ORDER_NOUN_ONE if orders.size() == 1 else HudCraftingVocab.BENCH_ORDER_NOUN_MANY,
		crafters,
		HudCraftingVocab.BENCH_CRAFTER_NOUN_ONE if crafters == 1 else HudCraftingVocab.BENCH_CRAFTER_NOUN_MANY,
		spare]

## Everybody the sim staffed on an order — at the tool plus by hand, before any muster loan.
func _order_crew(order: Dictionary) -> int:
	return int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0)) \
		+ int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))

## **THE ORDER'S SUB LINE, ONE LINE** — the sim's refusal VERBATIM when the order is blocked, else
## `<grade> · done in ≈T turns · <n> set aside`; a loan to the hunt rides either as a trailing clause.
##
## **T IS `ceil(remaining work / rate_per_turn)`, FLOORED AT ONE TURN**, over `rate_per_turn` — the sim's
## one rate authority, tool join and muster loan already in it — and over the work of every item in
## flight. It is omitted at a rate of zero (nobody on it). **A blocked order quotes no estimate**: a
## "done in 3 turns" beside "Short 0.6 fibre" would promise progress that is not happening.
func _order_sub_text(order: Dictionary) -> String:
	var parts: Array[String] = []
	var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, ""))
	if blocked != "":
		parts.append(blocked)
	else:
		var grade := String(order.get(HudCraftingVocab.ORDER_OUTPUT_GRADE_KEY, ""))
		if grade != "":
			parts.append(grade)
		var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
		if rate > 0.0:
			var remaining := _order_work_total(order) - float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0))
			parts.append(_order_estimate_clause(remaining, rate))
		var aside := _drawn_total(order.get(HudCraftingVocab.ORDER_DRAWN_INPUTS_KEY, []))
		if aside > 0.0:
			parts.append(HudCraftingVocab.ORDER_SET_ASIDE_FORMAT % _amount_text(aside))
	var lent := int(order.get(HudCraftingVocab.ORDER_LENT_TO_HUNT_KEY, 0))
	if lent > 0:
		parts.append(HudCraftingVocab.ORDER_LENT_FORMAT % lent)
	return HudCraftingVocab.BENCH_SUB_SEPARATOR.join(parts)

## The work the order's items in flight cost in all: one item's `work` times how many are in flight (at
## least one, so an order with nothing drawn yet still has a denominator).
func _order_work_total(order: Dictionary) -> float:
	var in_flight := maxi(int(order.get(HudCraftingVocab.ORDER_ITEMS_IN_FLIGHT_KEY, 0)),
		HudCraftingVocab.ORDER_MIN_ITEMS_IN_FLIGHT)
	return float(order.get(HudCraftingVocab.ORDER_WORK_KEY, 0.0)) * float(in_flight)

func _order_estimate_clause(remaining: float, rate: float) -> String:
	var turns := maxi(int(ceilf(remaining / rate)), HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS)
	if turns == HudCraftingVocab.BENCH_ESTIMATE_MIN_TURNS:
		return HudCraftingVocab.ORDER_ESTIMATE_ONE
	return HudCraftingVocab.ORDER_ESTIMATE_FORMAT % turns

## Σ of a `{material_id, amount}` list.
func _drawn_total(rows: Variant) -> float:
	var total := 0.0
	if rows is Array:
		for row in rows:
			if row is Dictionary:
				total += float((row as Dictionary).get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0))
	return total

## `fibre 3.2 · hide 1.0` — a `{material_id, amount}` list in words, for a tooltip.
func _drawn_clauses(rows: Variant) -> String:
	var clauses: Array[String] = []
	if rows is Array:
		for row in rows:
			if not (row is Dictionary):
				continue
			var input: Dictionary = row
			clauses.append(HudCraftingVocab.ASIDE_CLAUSE_FORMAT % [
				String(input.get(HudCraftingVocab.DRAWN_INPUT_MATERIAL_ID_KEY, "")),
				_amount_text(float(input.get(HudCraftingVocab.DRAWN_INPUT_AMOUNT_KEY, 0.0)))])
	return HudCraftingVocab.ASIDE_SEPARATOR.join(clauses)

## **THE ORDER'S OWN `Priority: Normal` LINK** — the work inspector's word and the SAME
## `build_work_priority_picker` the bench-wide link used, now one per order. Reached by meta, since a
## face search would find a control in two panels.
func _build_order_priority_link(index: int, order: Dictionary) -> Button:
	var level := HudWorkVocab.work_priority_of(
		order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL))
	var ink := HudStyle.INK if level == HudWorkVocab.WORK_PRIORITY_NORMAL else HudWorkVocab.work_priority_ink(level)
	var link := HudWidgets.build_inline_link(
		HudCraftingVocab.ORDER_PRIORITY_FORMAT % String(HudWorkVocab.WORK_PRIORITY_FACES[level]), ink,
		func() -> void: _toggle_priority_picker(index))
	link.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var tip_lines: Array = [HudWorkVocab.WORK_PRIORITY_HINT]
	if level == HudWorkVocab.WORK_PRIORITY_HIGH:
		tip_lines.append(HudCraftingVocab.ORDER_PRIORITY_HIGH_TIP)
	link.tooltip_text = HudFormat.join_tooltip_lines(tip_lines)
	link.set_meta(HudCraftingVocab.ORDER_PRIORITY_LINK_META, index)
	link.set_meta(HudCraftingVocab.ORDER_PRIORITY_META, level)
	return link

## Show or hide ONE order's rank picker, and re-render against the payload already held — the
## `_toggle_fold` idiom, for its reason: this card is rebuilt on every snapshot anyway.
func _toggle_priority_picker(index: int) -> void:
	_priority_order = HudCraftingVocab.NO_ORDER if _priority_order == index else index
	if not _payload.is_empty():
		render(_payload)

## **THE RANK COMMAND** — `bench_priority <faction> <band> order <i> high|normal|low`.
##
## ⛔ **NO OPTIMISTIC OVERLAY AND THEREFORE NO ROLLBACK HANDLE**: the order's `priority` is captured LIVE
## and the server re-captures after every command, so the new mark arrives on THIS command's own
## recapture. The picker CLOSES on the pick, exactly as the work inspector's does.
func _commit_priority(index: int, level: String) -> void:
	_priority_order = HudCraftingVocab.NO_ORDER
	bench_priority_requested.emit(index, HudWorkVocab.work_priority_of(level))
	if not _payload.is_empty():
		render(_payload)

## **THE AUTO SWITCH** - a small pill (track plus knob) with the caption under it in the Made/Crafters
## caption style. On, the track, knob and caption take the amber ink; off, they are muted. Pressing it
## asks for the opposite state (`bench_auto ... on|off`); no optimistic overlay, the recapture re-renders.
func _build_auto_switch(on: bool) -> Control:
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var ink := HudStyle.WARN if on else HudStyle.INK_FAINT
	var track_size := HudCraftingVocab.AUTO_SWITCH_TRACK_SIZE
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = HudCraftingVocab.BENCH_AUTO_TOOLTIP
	button.custom_minimum_size = track_size
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var track := StyleBoxFlat.new()
	track.bg_color = HudStyle.WARN.darkened(HudCraftingVocab.AUTO_AMBER_DARKEN) if on else HudStyle.LINE
	track.border_color = HudStyle.WARN if on else HudStyle.LINE
	track.set_border_width_all(HudCraftingVocab.AUTO_SWITCH_BORDER)
	track.set_corner_radius_all(int(track_size.y))
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, track)
	var knob := Panel.new()
	knob.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var knob_style := StyleBoxFlat.new()
	knob_style.bg_color = ink
	knob_style.set_corner_radius_all(int(HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE))
	knob.add_theme_stylebox_override("panel", knob_style)
	knob.size = Vector2.ONE * HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE
	var knob_y := (track_size.y - HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE) * 0.5
	var knob_x := HudCraftingVocab.AUTO_SWITCH_INSET + HudCraftingVocab.AUTO_SWITCH_BORDER
	if on:
		knob_x = track_size.x - HudCraftingVocab.AUTO_SWITCH_KNOB_SIZE - knob_x
	knob.position = Vector2(knob_x, knob_y)
	button.add_child(knob)
	button.set_meta(HudCraftingVocab.BENCH_AUTO_SWITCH_META, on)
	button.pressed.connect(func() -> void: bench_auto_requested.emit(not on))
	column.add_child(button)
	var caption := Label.new()
	caption.text = HudCraftingVocab.BENCH_AUTO_CAPTION.to_upper()
	caption.add_theme_font_size_override("font_size", HudCraftingVocab.CREW_CAPTION_FONT_SIZE)
	caption.add_theme_color_override("font_color", ink)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	HudWidgets.set_label_tooltip(caption, HudCraftingVocab.BENCH_AUTO_TOOLTIP)
	column.add_child(caption)
	return column

## The small amber `AUTO` tag after an order's name: uppercase, in a thin amber-bordered box.
func _build_auto_tag(index: int) -> Control:
	var box := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	style.border_color = HudStyle.WARN.darkened(HudCraftingVocab.AUTO_AMBER_DARKEN)
	style.set_border_width_all(HudCraftingVocab.AUTO_SWITCH_BORDER)
	style.set_corner_radius_all(HudCraftingVocab.AUTO_TAG_CORNER_RADIUS)
	style.content_margin_left = HudCraftingVocab.AUTO_TAG_PADDING_H
	style.content_margin_right = HudCraftingVocab.AUTO_TAG_PADDING_H
	style.content_margin_top = HudCraftingVocab.AUTO_TAG_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.AUTO_TAG_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var label := Label.new()
	label.text = HudCraftingVocab.AUTO_TAG_TEXT.to_upper()
	label.add_theme_font_size_override("font_size", HudCraftingVocab.AUTO_TAG_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.WARN)
	box.add_child(label)
	box.set_meta(HudCraftingVocab.AUTO_TAG_META, index)
	return box

## The amber underlined Skip link under the bench's blocked line.
func _build_auto_skip_link() -> Control:
	var holder := MarginContainer.new()
	holder.add_theme_constant_override("margin_top", HudCraftingVocab.AUTO_SKIP_TOP_MARGIN)
	var link := HudWidgets.build_inline_link(HudCraftingVocab.AUTO_SKIP_LINK, HudStyle.WARN,
		func() -> void: bench_auto_skip_requested.emit())
	link.set_meta(HudCraftingVocab.AUTO_SKIP_META, true)
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	holder.add_child(link)
	return holder

func _order_is_auto(orders: Array, index: int) -> bool:
	return index >= 0 and index < orders.size() and orders[index] is Dictionary \
		and bool((orders[index] as Dictionary).get(HudCraftingVocab.ORDER_AUTO_KEY, false))

## "Auto skipped - back when <materials> is in" for ONE item, off the item's suggested offer's
## `shortfalls`; the free-bench line when nothing is short.
func _auto_skipped_note(ledger_row: Dictionary) -> String:
	var materials: Array[String] = []
	if not ledger_row.is_empty():
		var offer: Dictionary = ledger_row["offer"]
		for row_variant in offer.get(HudCraftingVocab.OFFER_SHORTFALLS_KEY, []):
			if row_variant is Dictionary:
				materials.append(String((row_variant as Dictionary).get(
					HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, "")))
	if materials.is_empty():
		return HudCraftingVocab.AUTO_SKIPPED_FREE
	return HudCraftingVocab.AUTO_SKIPPED_FORMAT % HudCraftingVocab.AUTO_SKIPPED_MATERIAL_SEPARATOR.join(materials)

# ---- the ledger -------------------------------------------------------------

## **ONE TABLE IN FOLDABLE SECTIONS, ONE ROW PER ITEM, AND EVERY ROW IS A JOIN.** `CraftOffer.
## outputItemId` is the key twice over: it groups an item's offers into ONE row, and it joins that row
## onto `equipment_batches` for the grades and the counts. The suggested offer supplies the row's
## cost and refusal. Neither the offers nor the batches can answer alone — which is why the
## ledger is built here rather than off either array on its own.
func _build_ledger(payload: Dictionary) -> void:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var batches_by_item := _equipment_by_item(band)
	# **THE SAME GROUPING THE RAIL BUILDS, BUILT ONCE** — the Owned cell of a stock row reports the
	# band's pile of the material that row makes, which is the rail's own fact read from the ledger.
	var batches_by_material := _batches_by_material(band)

	var table := VBoxContainer.new()
	table.add_theme_constant_override("separation", 0)
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.add_child(_build_column_heads())
	table.add_child(_rule(HudStyle.LINE))

	# **KITS LEAD THE LEDGER** (#780): the whole-kit order is the first thing a player reaches for, and
	# Gear below it stays the per-item view.
	_add_kits_section(table, band, payload)

	for section in _ledger_sections(band, payload):
		var head_name := String(section["head"])
		table.add_child(_build_group_head(head_name))
		table.add_child(_rule(HudStyle.LINE))
		if _is_folded(head_name):
			# A folded group keeps its head and hides its rows — the way back is the caret, which is
			# what a head buys that a column never could.
			continue
		# **SORTED BY URGENCY — worn first, untouched last.** The player's real question is "what am I
		# about to lose?", so the ledger opens on the answer; a full-life row is DIMMED to the bottom
		# rather than hidden, because a kit you own and never use is information too.
		var rows: Array = section["rows"]
		rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return _urgency_key(a["offer"], batches_by_item) < _urgency_key(b["offer"], batches_by_item))
		for row in rows:
			table.add_child(_build_ledger_row(row, batches_by_item, batches_by_material, payload))
			# **THE PICKER OPENS DIRECTLY UNDER ITS ROW, INSIDE THE LEDGER**, spanning the table's width —
			# the choice sits beside the thing being chosen for, and it pushes the rows below it down
			# rather than floating over them.
			if String(row["key"]) == _picker_row and not _picker_in_suggestions:
				table.add_child(_build_make_picker(row, payload))
			# A hairline UNDER each row rather than separation between them: the rule is what makes a
			# four-column row read across, and separation alone leaves four stacks side by side.
			table.add_child(_rule(HudStyle.LINE_SOFT))
	_main.add_child(table)

## **THE SECTIONS, IN THE ORDER THEY RENDER: `Kit`, `Bench tools`, `Materials`** — the three
## published groups, one head each. Each section holds ROWS, not offers (`_ledger_rows`).
func _ledger_sections(band: Dictionary, payload: Dictionary) -> Array:
	var by_group := {}
	for row in _ledger_rows(band, payload):
		var group := String(row["group"])
		if not by_group.has(group):
			by_group[group] = []
		by_group[group].append(row)
	var sections: Array = []
	for group in HudCraftingVocab.GROUP_ORDER:
		var rows: Array = by_group.get(group, [])
		if rows.is_empty():
			continue
		sections.append({"head": String(HudCraftingVocab.GROUP_HEADS[group]), "rows": rows})
	return sections

## **ONE ROW PER THING MADE.** The band's offers grouped by what they make — the sim's own row key: an
## equipment recipe by its `outputItemId` (a spear pointed with bone and a spear knapped from stone are
## one row), a MATERIAL recipe by the material its first material output names, read off the recipe
## book (two recipes that twist cordage are one row). Rows come out in the order each thing's FIRST
## offer appears on the wire.
##
## Each row is `{key, group, name, offers, offer}`: `offer` is the SUGGESTED one — the sim marks exactly
## one per row — and it is what the row's cost and refusal are read off. The row's name is
## that offer's `displayName`, which the sim publishes as the ITEM's name on every one of its offers.
func _ledger_rows(band: Dictionary, payload: Dictionary) -> Array:
	var rows: Array = []
	var by_key := {}
	for offer_variant in band.get(HudCraftingVocab.BAND_CRAFT_OFFERS_KEY, []):
		if not (offer_variant is Dictionary):
			continue
		var offer: Dictionary = offer_variant
		var key := _row_key_of(offer, payload)
		if not by_key.has(key):
			var row := {
				"key": key,
				"group": String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, "")),
				"offers": [],
				"offer": offer,
			}
			by_key[key] = row
			rows.append(row)
		var held: Dictionary = by_key[key]
		held["offers"].append(offer)
		if bool(offer.get(HudCraftingVocab.OFFER_SUGGESTED_KEY, false)):
			held["offer"] = offer
	return rows

## The row an offer belongs to: its item, or — for a recipe that makes a material — that material,
## resolved through the recipe book because the offer carries no material id. A recipe the book does
## not hold (the catalogues not yet ingested) keys by its own id, so it still gets a row of its own.
func _row_key_of(offer: Dictionary, payload: Dictionary) -> String:
	var item_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, ""))
	if item_id != "":
		return item_id
	var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	var material_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_MATERIAL_ID_KEY, ""))
	if material_id == "":
		material_id = String(_stock_output(_recipe_of(recipe_id, payload)).get(
			HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, ""))
	if material_id != "":
		return HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % material_id
	return HudCraftingVocab.LEDGER_STOCK_ROW_KEY_FORMAT % recipe_id

## The row named `key` in the payload's band, `{}` when it is gone.
func _row_in(payload: Dictionary, key: String) -> Dictionary:
	if key == NO_ROW:
		return {}
	var rows := _ledger_rows(payload.get(PAYLOAD_BAND, {}), payload)
	for row in rows:
		if String(row["key"]) == key:
			return row
	# **A CRAFT SUGGESTION NAMES A MATERIAL BY ITS BARE ID** (`hurdles`) while its ledger row is keyed
	# `material:hurdles`, so the join found nothing: the Queue button was dead, the name fell back to the
	# raw id and the reason read as kit wording. An item's own row always wins above.
	var material_key := HudCraftingVocab.LEDGER_MATERIAL_ROW_KEY_FORMAT % key
	for row in rows:
		if String(row["key"]) == material_key:
			return row
	return {}

func _row_on_bench(row: Dictionary) -> bool:
	for offer in row["offers"]:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_ON_BENCH_KEY, false)):
			return true
	return false

## Whether the player MAY QUEUE any recipe of the row — `queueable` (every craft learned), not `available`.
func _row_queueable(row: Dictionary) -> bool:
	for offer in row["offers"]:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			return true
	return false

## **THE RECIPE THE PICKER OPENS ON**: the suggested one when it is `queueable`, else the first that
## is, else nothing. The sim's own pick already prefers a runnable recipe, so the fallback matters
## only when the suggestion and the queue gate disagree.
func _default_choice(row: Dictionary) -> String:
	var suggested: Dictionary = row["offer"]
	if bool(suggested.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
		return String(suggested.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	for offer in row["offers"]:
		if bool((offer as Dictionary).get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			return String((offer as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	return ""

func _choice_is_available(row: Dictionary, recipe_id: String) -> bool:
	for offer in row["offers"]:
		var candidate: Dictionary = offer
		if String(candidate.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")) == recipe_id:
			return bool(candidate.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false))
	return false

## **THE VIEW STATE IS CHECKED AGAINST EVERY NEW PAYLOAD BEFORE IT IS DRAWN.** A picker whose row has
## gone or dropped to one recipe closes — there is nothing left to choose — and so does one opened from
## a suggestion the sim no longer publishes (the queue now covers it); a suggestion's picker takes the
## suggestion's CURRENT count, so Start never queues a shortfall that has since shrunk; a chosen recipe
## that is no longer queueable falls back to the default rule rather than leaving Start pointed at a
## build the sim would refuse; a popup whose row is gone or has one recipe left closes.
func _reconcile_recipe_view(payload: Dictionary) -> void:
	if _picker_row != NO_ROW:
		var row := _row_in(payload, _picker_row)
		var suggestion := _suggestion_in(payload, _picker_row) if _picker_in_suggestions else {}
		if row.is_empty() or (row["offers"] as Array).size() < 2 \
				or (_picker_in_suggestions and suggestion.is_empty()):
			_reset_picker()
		else:
			if _picker_in_suggestions:
				_picker_count = int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, _picker_count))
			if not _choice_is_available(row, _picker_choice):
				_picker_choice = _default_choice(row)
	# A kit picker for a kit the sim no longer publishes has nothing left to order.
	if _kit_picker != NO_ROW and _kit_need_in(payload.get(PAYLOAD_BAND, {}), _kit_picker).is_empty():
		_reset_kit_picker()
	if _popup_row != NO_ROW:
		var popped := _row_in(payload, _popup_row)
		if popped.is_empty() or (popped["offers"] as Array).size() < 2:
			_close_recipes_popup()

func _is_folded(head_name: String) -> bool:
	return bool(_folded.get(head_name, false))

## The sort key: the PUBLISHED life severity first (worn before running-down before comfortable),
## then how much condition is left, so a spent row leads its severity band. A row with no equipment
## behind it (a stock recipe) sorts after everything with condition to report.
##
## **CONDITION STILL DECIDES THE ORDER THOUGH THE LEDGER PRINTS NONE OF IT.** The player's question
## here is "what does it cost to rebuild", and the rows worth rebuilding first are the worn ones — so
## `life_severity` and `remaining` are read as a RANKING, which is a different use from the readout
## the role cards own and does not restate it anywhere on screen.
func _urgency_key(offer: Dictionary, batches_by_item: Dictionary) -> float:
	var batch := _batch_for(offer, batches_by_item)
	if batch.is_empty():
		return float(HudCraftingVocab.LIFE_SEVERITY_RANK_UNKNOWN) * HudConst.PROGRESS_PERCENT_SCALE
	var rank: int = HudCraftingVocab.LIFE_SEVERITY_RANK.get(
		String(batch.get(HudCraftingVocab.EQUIPMENT_LIFE_SEVERITY_KEY, "")),
		HudCraftingVocab.LIFE_SEVERITY_RANK_UNKNOWN)
	return float(rank) * HudConst.PROGRESS_PERCENT_SCALE \
		+ clampf(float(batch.get(HudCraftingVocab.EQUIPMENT_REMAINING_KEY, 0.0)), 0.0,
			HudConst.PROGRESS_PERCENT_SCALE)

func _build_column_heads() -> Control:
	var row := _ledger_row_container()
	var heads := [HudCraftingVocab.LEDGER_COLUMN_ITEM, HudCraftingVocab.LEDGER_COLUMN_OWNED,
		HudCraftingVocab.LEDGER_COLUMN_COST, HudCraftingVocab.LEDGER_COLUMN_ACTION]
	var widths := [0.0, _col_w(HudCraftingVocab.COLUMN_OWNED_WIDTH), _col_w(HudCraftingVocab.COLUMN_COST_WIDTH),
		_col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH)]
	for i in range(heads.size()):
		var label := Label.new()
		label.text = String(heads[i]).to_upper()
		label.add_theme_font_size_override("font_size", HudCraftingVocab.COLUMN_HEAD_FONT_SIZE)
		label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		row.add_child(_column_cell(label, float(widths[i]), i == 0))
	return row

## **ONE HEAD BUILDER FOR ALL THREE SECTIONS — `Kit`, `Bench tools`, `Materials` — so they read as
## one family.** A caret leads it and the whole head is the
## click target, which is why it is a `Button` stripped of its chrome rather than a Label with a
## button beside it: a head that only responded on its glyph would be a head you have to aim at.
##
## The folded head DIMS. It is still there and still says what it is hiding, which is the difference
## between folding a group away and losing it.
func _build_group_head(head_name: String) -> Control:
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_top", HudCraftingVocab.GROUP_HEAD_TOP_MARGIN)
	var folded := _is_folded(head_name)
	var head := Button.new()
	head.text = (HudCraftingVocab.GROUP_HEAD_FORMAT % [
		HudCraftingVocab.GROUP_HEAD_CARET_FOLDED if folded else HudCraftingVocab.GROUP_HEAD_CARET_OPEN,
		head_name]).to_upper()
	head.flat = true
	head.focus_mode = Control.FOCUS_NONE
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.add_theme_stylebox_override("normal", HudStyle.empty_stylebox())
	head.add_theme_stylebox_override("hover", HudStyle.empty_stylebox())
	head.add_theme_stylebox_override("pressed", HudStyle.empty_stylebox())
	head.add_theme_stylebox_override("focus", HudStyle.empty_stylebox())
	head.add_theme_font_size_override("font_size", HudCraftingVocab.GROUP_HEAD_FONT_SIZE)
	head.add_theme_color_override("font_color",
		HudStyle.INK_FAINT if folded else HudStyle.INK_DIM)
	head.add_theme_color_override("font_hover_color", HudStyle.INK)
	head.add_theme_color_override("font_pressed_color", HudStyle.INK)
	# Reached by IDENTITY, never by its face — the `HudWidgets.POLICY_RUNG_META` idiom. The meta is the
	# head's own name, which is also the key its fold state is held under.
	head.set_meta(HudCraftingVocab.GROUP_HEAD_META, head_name)
	head.pressed.connect(func() -> void: _toggle_fold(head_name))
	host.add_child(head)
	return host

## Fold or unfold a group and re-render the panel against the payload it is already holding. A rebuild
## rather than a `visible` flip because the ledger is rebuilt on every snapshot anyway, and a hidden
## subtree waiting to be shown is a second representation of the same state.
func _toggle_fold(head_name: String) -> void:
	_folded[head_name] = not _is_folded(head_name)
	if not _payload.is_empty():
		render(_payload)

## One ledger row, for one ITEM. **Its cells describe the SUGGESTED offer** — the recipe the sim
## would start and the picker opens on — while the Owned cell reads every batch of the item, whatever
## recipe made it.
func _build_ledger_row(ledger_row: Dictionary, batches_by_item: Dictionary,
		batches_by_material: Dictionary, payload: Dictionary) -> Control:
	var offer: Dictionary = ledger_row["offer"]
	var row := _ledger_row_container()
	var group := String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, ""))
	var batch := _batch_for(offer, batches_by_item)
	# **THE SHRUG IS DIMMED, NOT HIDDEN.** "Not needed yet" arrives with its own severity precisely so
	# it can read as the shrug it is — a neutral offer on a kit that is not worn is nothing to do, and
	# styling it like a shortage would make a problem out of a non-problem.
	#
	# **IT DIMS THE ROW'S INFORMATION, NEVER ITS CONTROLS.** The item's name and role line, the Owned
	# and cost cells and the reason under the button wear the dim; the Make button and the `N recipes`
	# link do not, and nothing above either may — a `modulate` on the row (or on the whole item cell)
	# would fade them with it, and a faded control reads as a DISABLED one. A player read a live Make
	# on an untouched Hoes row as "can't make it" exactly that way.
	var shrug := _is_shrug(ledger_row, batch)
	var item_cell := _build_item_cell(ledger_row, payload, shrug)
	var owned := _build_owned_cell(offer, _batches_for(offer, batches_by_item), group, payload,
		batches_by_material)
	owned.set_meta(HudCraftingVocab.OWNED_CELL_META,
		String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, "")))
	var cost_cell := _build_cost_cell(offer, payload)
	if shrug:
		for info_cell: Control in [owned, cost_cell]:
			_dim_shrug(info_cell)
	row.add_child(_column_cell(item_cell, 0.0, true))
	row.add_child(_column_cell(owned, _col_w(HudCraftingVocab.COLUMN_OWNED_WIDTH), false))
	row.add_child(_column_cell(cost_cell, _col_w(HudCraftingVocab.COLUMN_COST_WIDTH), false))
	row.add_child(_column_cell(_build_action_cell(ledger_row, shrug),
		_col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH), false))
	return row

## Fade one piece of a shrug row's INFORMATION — the one place `DIMMED_ROW_ALPHA` is applied, so the
## cells and the reason line cannot drift apart. Never handed a control — the Make button or the
## `N recipes` link — nor any container holding one (`_build_ledger_row`).
func _dim_shrug(info: Control) -> void:
	info.modulate = Color(1.0, 1.0, 1.0, HudCraftingVocab.DIMMED_ROW_ALPHA)

## **A ROW THE PLAYER HAS NOTHING TO DO ABOUT — a kit they own and have never used.** Two published
## facts, no threshold of ours: the sim called the offer NEUTRAL (so it is not a shortage and not a
## first tool), and the item is at FULL condition, meaning nothing has been spent on it.
##
## **"Nothing spent" is the test, not "comfortable".** A `healthy` life severity covers a sled at 42
## turns left, which is a real thing the player is using and must read at full strength; the shrug is
## the item that has never been touched. `remaining` is the published 0–100 condition of the unit in
## hand, so `>= 100` is exactly the sim's own `Untouched` — reached from the number rather than by
## matching its WORDING, which is a resolved string this panel may render and must not parse. A tier
## shipping a lower `starting_durability` simply never dims, which is the conservative direction:
## nothing is hidden, one row merely reads at full strength.
func _is_shrug(ledger_row: Dictionary, batch: Dictionary) -> bool:
	if _row_on_bench(ledger_row):
		return false
	var offer: Dictionary = ledger_row["offer"]
	if String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")) != HudCraftingVocab.SEVERITY_NEUTRAL:
		return false
	if batch.is_empty() or int(batch.get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0)) <= 0:
		return false
	return float(batch.get(HudCraftingVocab.EQUIPMENT_REMAINING_KEY, 0.0)) \
		>= HudConst.PROGRESS_PERCENT_SCALE

## The item's name, then ONE second line: the `N recipes` link on an item with more than one recipe,
## else the role line a single-recipe row has always carried. **The link REPLACES the role line rather
## than stacking under it**, which is what keeps every row two lines tall: a kit row's role line names
## the craft that makes it, and an item with several recipes has several crafts, so the row cannot
## name one of them honestly — the popup is where the recipes are told apart.
##
## **On a shrug row (`shrug`) the name and the role line dim label by label, never the column**, since
## the column may hold the `N recipes` link, a live control a fade would make read as disabled.
func _build_item_cell(ledger_row: Dictionary, payload: Dictionary, shrug: bool) -> Control:
	var offer: Dictionary = ledger_row["offer"]
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	var name_label := Label.new()
	name_label.text = String(offer.get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, ""))
	name_label.add_theme_font_size_override("font_size", HudCraftingVocab.ITEM_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	_clip_label(name_label, _item_wrap_width)
	if shrug:
		_dim_shrug(name_label)
	column.add_child(name_label)
	var recipe_count := (ledger_row["offers"] as Array).size()
	if recipe_count > 1:
		column.add_child(_build_recipes_link(String(ledger_row["key"]), recipe_count))
		return column
	var role := _role_line(offer, payload)
	if role != "":
		var role_label := Label.new()
		role_label.text = role
		role_label.add_theme_font_size_override("font_size", HudCraftingVocab.ITEM_ROLE_FONT_SIZE)
		role_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		HudWidgets.set_label_tooltip(role_label, String(_tool_benefit(offer, payload).get("tooltip", "")))
		_clip_label(role_label, _item_wrap_width)
		if shrug:
			_dim_shrug(role_label)
		column.add_child(role_label)
	return column

## What this row IS, joined out of published fields: a TOOL names the material it bounds, a STOCK
## recipe names the characteristic its input is SPENT worst-first on, and a KIT row names the craft
## that makes it. A join that finds nothing renders no second line rather than an invented one.
##
## **THE STOCK BRANCH IS ALREADY THE MATERIAL-ONLY GATE.** `group == "stock"` is the wire's own
## `"this recipe makes a material"` — derived sim-side as `output_equipment_id().is_none()`, the same
## predicate behind `outputs_only_materials()` and behind an empty `outputItemId` — so a recipe
## reaching here can never stamp a grade, and the axis it names is a SPEND ORDER. See
## `HudCraftingVocab.ROLE_STOCK_FORMAT` for why the clause survived the quality claim that did not.
func _role_line(offer: Dictionary, payload: Dictionary) -> String:
	var group := String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, ""))
	var recipe := _recipe_of(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")), payload)
	if group == HudCraftingVocab.GROUP_TOOL:
		var benefit := _tool_benefit(offer, payload)
		if not benefit.is_empty():
			return String(benefit["line"])
		var served := _tool_material_names(String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, "")), payload)
		if served != "":
			return HudCraftingVocab.ROLE_TOOL_FORMAT % served
	var craft_name := _craft_display_name(
		String(recipe.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")), payload)
	if group == HudCraftingVocab.GROUP_STOCK:
		for input_variant in recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, []):
			if not (input_variant is Dictionary):
				continue
			var input: Dictionary = input_variant
			var axis := String(input.get("reads_axis", ""))
			if axis == "":
				continue
			# **THE CRAFT LEADS AND THE MATERIAL IS ABSENT.** The material is named twice already on
			# this row — the cost cell and the sim's own refusal — so the axis is the only fact this
			# line adds, and leading with the craft keeps line two a category on every row. What the
			# axis buys the player here is the DRAW ORDER: the bench spends his worst stock on it
			# first and leaves the good stock standing.
			if craft_name == "":
				return HudCraftingVocab.ROLE_STOCK_NO_CRAFT_FORMAT % axis
			return HudCraftingVocab.ROLE_STOCK_FORMAT % [craft_name, axis]
	return craft_name

## **EVERY MATERIAL A BENCH TOOL SERVES** (a tool bounds a CRAFT LINE: the loom serves fibre AND cordage),
## in catalogue order. `[]` when none names it.
func _tool_materials(item_id: String, payload: Dictionary) -> Array[Dictionary]:
	var served: Array[Dictionary] = []
	if item_id == "":
		return served
	for material_variant in payload.get(PAYLOAD_MATERIALS, []):
		if material_variant is Dictionary and String((material_variant as Dictionary).get(
				HudCraftingVocab.MATERIAL_TOOL_ITEM_ID_KEY, "")) == item_id:
			served.append(material_variant)
	return served

## The first material a tool serves: the line's hand-work figures are read off it. `{}` when none.
func _tool_material(item_id: String, payload: Dictionary) -> Dictionary:
	var served := _tool_materials(item_id, payload)
	return served[0] if not served.is_empty() else {}

## The served materials' ids joined for a clause: `fibre and cordage`, `hide, leather and bone`.
func _tool_material_names(item_id: String, payload: Dictionary) -> String:
	var ids: Array[String] = []
	for material in _tool_materials(item_id, payload):
		ids.append(String(material.get(HudCraftingVocab.MATERIAL_ID_KEY, "")))
	if ids.size() <= 1:
		return "".join(ids)
	var last: String = ids.pop_back()
	return HudCraftingVocab.ROLE_TOOL_LIST_FORMAT % [HudCraftingVocab.ROLE_TOOL_LIST_SEPARATOR.join(ids), last]

## A tool's declared craft stat off the parsed equipment config - the first tier's value, else the
## item's own; `NAN` when the config does not carry it (never a guessed number).
static func _tool_stat(config: Dictionary, item_id: String, stat: String) -> float:
	var items: Variant = config.get(HudCraftingVocab.EQUIPMENT_ITEMS_KEY, {})
	if not (items is Dictionary) or not (items as Dictionary).has(item_id):
		return NAN
	var item: Dictionary = (items as Dictionary)[item_id]
	var layers: Array = []
	var tiers: Variant = item.get(HudCraftingVocab.EQUIPMENT_TIERS_KEY, [])
	if tiers is Array and not (tiers as Array).is_empty():
		layers.append((tiers as Array)[0])
	layers.append(item)
	for layer in layers:
		if not (layer is Dictionary):
			continue
		for effect in (layer as Dictionary).get(HudCraftingVocab.EQUIPMENT_EFFECTS_KEY, []):
			if effect is Dictionary and String((effect as Dictionary).get(
					HudCraftingVocab.EQUIPMENT_STAT_KEY, "")) == stat:
				return float((effect as Dictionary).get(HudCraftingVocab.EQUIPMENT_EQUIPPED_KEY, NAN))
	return NAN

## The band name a 0..1 reading falls in, off the published legend (never a table typed here).
func _band_name_at(value: float, payload: Dictionary) -> String:
	var band_name := ""
	for band_variant in payload.get(PAYLOAD_BAND_LEGEND, []):
		if not (band_variant is Dictionary):
			continue
		var band: Dictionary = band_variant
		if value >= float(band.get(HudCraftingVocab.BAND_LEGEND_FROM_KEY, 0.0)):
			band_name = String(band.get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, ""))
	return band_name

static func _speed_text(multiple: float) -> String:
	var rounded := snappedf(multiple, HudCraftingVocab.ROLE_TOOL_SPEED_STEP)
	if is_equal_approx(rounded, roundf(rounded)):
		return str(int(roundf(rounded)))
	return "%.1f" % rounded

## **WHAT A BENCH TOOL BUYS AGAINST BARE HANDS** - `{line, tooltip}`, or `{}` when any number the
## claim stands on is not on the wire (the caller then states only the material it bounds).
func _tool_benefit(offer: Dictionary, payload: Dictionary) -> Dictionary:
	if String(offer.get(HudCraftingVocab.OFFER_GROUP_KEY, "")) != HudCraftingVocab.GROUP_TOOL:
		return {}
	var item_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, ""))
	var material := _tool_material(item_id, payload)
	var config: Dictionary = payload.get(PAYLOAD_EQUIPMENT_CONFIG, {})
	if material.is_empty() or config.is_empty():
		return {}
	var tool_speed := _tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_SPEED)
	var ceiling := _tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_QUALITY_CEILING)
	var hand_rate := float(material.get(HudCraftingVocab.MATERIAL_HAND_RATE_KEY, 0.0))
	if is_nan(tool_speed) or is_nan(ceiling) or hand_rate <= 0.0:
		return {}
	var band := _band_name_at(ceiling, payload)
	if band == "":
		return {}
	# **THE LINE NAMES THE CRAFT, THE SAVING NAMES EVERY MATERIAL OF IT**: a tool bounds a craft line, so
	# `Weaving crafts 4x faster · 15% less fibre and cordage`, never one made material standing for all.
	var craft_name := _craft_display_name(String(material.get(HudCraftingVocab.MATERIAL_CRAFT_KEY, "")), payload)
	var served_names := _tool_material_names(item_id, payload)
	var line_subject := craft_name if craft_name != "" else served_names.capitalize()
	var tooltip_subject := craft_name.to_lower() if craft_name != "" else served_names
	var speed := _speed_text(tool_speed / hand_rate)
	var parts: Array[String] = [HudCraftingVocab.ROLE_TOOL_SPEED_FORMAT % [line_subject, speed]]
	var efficiency := _tool_stat(config, item_id, HudCraftingVocab.STAT_CRAFT_MATERIAL_EFFICIENCY)
	var saved_percent := 0 if is_nan(efficiency) else int(roundf((1.0 - efficiency) * 100.0))
	var saving_clause := ""
	if saved_percent > 0:
		parts.append(HudCraftingVocab.ROLE_TOOL_SAVING_FORMAT % [saved_percent, served_names])
		saving_clause = HudCraftingVocab.ROLE_TOOL_TOOLTIP_SAVING_FORMAT % [saved_percent, served_names]
	parts.append(HudCraftingVocab.ROLE_TOOL_QUALITY_FORMAT % band)
	var hand_clause := ""
	if bool(material.get(HudCraftingVocab.MATERIAL_HAND_WORKABLE_KEY, false)):
		var hand_band := _band_name_at(float(material.get(HudCraftingVocab.MATERIAL_HAND_CEILING_KEY, 0.0)), payload)
		if hand_band != "":
			hand_clause = HudCraftingVocab.ROLE_TOOL_TOOLTIP_HAND_FORMAT % hand_band
	var tool_name := String(offer.get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, item_id)).to_lower()
	return {
		"line": HudCraftingVocab.ROLE_TOOL_SEPARATOR.join(parts),
		"tooltip": HudCraftingVocab.ROLE_TOOL_TOOLTIP_FORMAT % [tool_name, tooltip_subject, speed,
			saving_clause, band, hand_clause],
	}

## **WHAT THE BAND HAS, AND HOW GOOD IT IS.** Three cases, and only one of them is a count:
##
## - A **stock** recipe reports the band's TOTAL of the material it makes — one number, summed across
##   its batches, with no `×` and no rating chips: the per-batch ratings are the material rail's fact
##   and this cell would only duplicate them. See `_build_stock_owned_cell`.
## - Owning **none** states the CONSEQUENCE rather than the arithmetic — `Not made`, the SAME wording
##   for a kit and for a bench tool, because the cell has to answer the column it sits under and that
##   column is `Owned`. The `group` still picks the chip's INK (a lacked kit is `DANGER`, a never-built
##   bench tool `INK_FAINT`), so the distinction survives as urgency rather than as a second sentence.
##   Keyed off `count`, NEVER off `remaining == 0`: a spent batch is removed, so worn-out and
##   never-made both read zero condition.
## - Owning **units** reads one line per GRADE, best first, with the counts of the batches sharing a
##   grade summed — two `good` batches at different wear are one line of `×5`, wear not being this
##   panel's fact. **TWO GRADES GET A LINE EACH**: `×5 · excellent` would be a lie, and every rule for
##   collapsing to one misleads — the best flatters, the worst alarms, and the batch actually in
##   service is chosen by wear rather than by quality, so it would move for a reason unrelated to what
##   the row claims.
##
## **NO TIER WORD REACHES THIS CELL AT ALL** — no `tier_id`: a row that must stay short has no line
## for it, and it would put the internal word `plain` in front of the player. Which tier the
## band holds is answered in the recipe popup's Owned column, on an item whose recipes make different
## tiers.
func _build_owned_cell(offer: Dictionary, batches: Array, group: String, payload: Dictionary,
		batches_by_material: Dictionary) -> Control:
	if group == HudCraftingVocab.GROUP_STOCK:
		return _build_stock_owned_cell(offer, payload, batches_by_material)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var lines := _owned_lines(batches, payload)
	if lines.is_empty():
		# **ONE WORDING, TWO COLOURS.** The cell sits under `Owned`, so it answers that question for
		# every group — a bench tool and a kit alike read `Not made`. What still differs is urgency,
		# and that is the chip's ink: a kit the band lacks has people working bare-handed this turn.
		var none_ink := HudStyle.INK_FAINT if group == HudCraftingVocab.GROUP_TOOL else HudStyle.DANGER
		column.add_child(_chip(HudCraftingVocab.OWNED_NONE, none_ink,
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE))
	for line_variant in lines:
		var line: Dictionary = line_variant
		column.add_child(_owned_line(int(line["count"]), String(line["grade"]), payload))
	return column

## **THE BAND'S TOTAL OF THE MATERIAL THIS ROW MAKES — ONE NUMBER, summed across its batches.**
##
## The cell used to state the recipe's YIELD here (`→ 1 hurdles`) on the premise that *a stock recipe
## owns nothing*, which was simply false: a crafted material is banked in `material_batches` like any
## other, and the same panel was already drawing the band's 5.0 hurdles in the rail 250px to the left
## while this cell — under a column head reading **Owned** — reported a number that was not an amount.
## The yield moved to the cost cell, where `inputs → output` gives the arrow its left-hand side.
##
## **THE PER-BATCH RATINGS ARE THE RAIL'S FACT, NOT THIS CELL'S**, which is why `_build_batch_row` is
## deliberately NOT reused here. Reusing it imported a 250px column's layout into a 172px one: at the
## shipped axis names (`hurdles` is rated `stoutness` / `span`) the chip pair wraps, and a two-batch
## pile then cost the ledger ~29px — measured as the difference that pushed the collapsed band-dock
## ledger past its room. The chips were paying that in duplicate: the rail shows the same batches at
## the same ratings, in the same panel, always visible.
##
## **AND WITHOUT THE CHIPS THE SPLIT MEANS NOTHING.** Equipment splits by GRADE because two grades are
## genuinely different objects and the grade appears nowhere else; strip a pile's ratings and its two
## lines are two indistinguishable numbers. So the split collapses with them, and what is left is the
## question a column headed *Owned* asks: how much have we got.
##
## **THE AMOUNT IS FRACTIONAL AND CARRIES NO `×`** (`BATCH_AMOUNT_FORMAT`, the rail's own spelling), but
## it is sized like the equipment column's count — a material total and a kit count are the same kind
## of number and should read as one.
func _build_stock_owned_cell(offer: Dictionary, payload: Dictionary,
		batches_by_material: Dictionary) -> Control:
	var recipe := _recipe_of(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")), payload)
	var output := _stock_output(recipe)
	if output.is_empty():
		return _empty_cell()
	var batches: Array = batches_by_material.get(
		String(output.get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, "")), [])
	if batches.is_empty():
		# **A MATERIAL THE BAND HOLDS NONE OF STATES THAT, not `0.0`** — and it states it in the
		# ledger's ONE none-wording, the same `Not made` a kit and a bench tool answer this column
		# with. What is different about a pile is its ink, not its sentence.
		return _chip(HudCraftingVocab.OWNED_NONE, HudStyle.INK_FAINT,
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE)
	var total := 0.0
	for batch_variant in batches:
		if batch_variant is Dictionary:
			total += float((batch_variant as Dictionary).get(HudCraftingVocab.BATCH_AMOUNT_KEY, 0.0))
	var held := Label.new()
	held.text = HudCraftingVocab.BATCH_AMOUNT_FORMAT % total
	held.add_theme_font_size_override("font_size", HudCraftingVocab.OWNED_COUNT_FONT_SIZE)
	held.add_theme_color_override("font_color", HudStyle.INK)
	return held

## **THE OUTPUT ROW THAT MAKES A RECIPE A STOCK RECIPE** — the first output that names a MATERIAL, and
## `{}` on a recipe whose outputs are equipment. Read by both surfaces that state the pass's yield: the
## Owned cell joins on its material id and the cost cell prints its amount beside it, and one lookup is
## what keeps the two from disagreeing about which output the arrow points at.
func _stock_output(recipe: Dictionary) -> Dictionary:
	for output_variant in recipe.get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
		if not (output_variant is Dictionary):
			continue
		var output: Dictionary = output_variant
		if String(output.get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, "")) != "":
			return output
	return {}

## One owned line: the count, then the grade as a chip. **A grade the published legend does not
## contain renders NO chip** — a start-stocked unit publishes `""`, and a spawn's kit was never on a
## bench and makes no quality claim to render.
func _owned_line(count: int, grade: String, payload: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var count_label := Label.new()
	count_label.text = HudCraftingVocab.OWNED_COUNT_FORMAT % count
	count_label.add_theme_font_size_override("font_size", HudCraftingVocab.OWNED_COUNT_FONT_SIZE)
	count_label.add_theme_color_override("font_color", HudStyle.INK)
	line.add_child(count_label)
	if _grade_rung(grade, payload) >= 0:
		line.add_child(_chip(grade, _grade_color(grade, payload),
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE))
	return line

## **THE BATCHES COLLAPSED TO ONE LINE PER GRADE, BEST FIRST.** Counts are summed across the batches
## sharing a grade because wear is what separates those batches and wear is not this panel's fact; the
## grades themselves are kept apart because they are genuinely different objects.
##
## A grade outside the published legend has no rung, so it sorts last — it is a claim about nothing
## rather than a bad one, and it renders without a chip.
func _owned_lines(batches: Array, payload: Dictionary) -> Array:
	var counts := {}
	for batch_variant in batches:
		if not (batch_variant is Dictionary):
			continue
		var batch: Dictionary = batch_variant
		var count := int(batch.get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
		# `count`, never `remaining == 0` — the two states a zero condition can mean are told apart on
		# the wire and must be told apart here.
		if count <= 0:
			continue
		var grade := String(batch.get(HudCraftingVocab.EQUIPMENT_GRADE_KEY, ""))
		counts[grade] = int(counts.get(grade, 0)) + count
	var grades: Array = counts.keys()
	grades.sort_custom(func(a: String, b: String) -> bool:
		return _grade_rung(a, payload) > _grade_rung(b, payload))
	var lines: Array = []
	for grade in grades:
		lines.append({"count": int(counts[grade]), "grade": String(grade)})
	return lines

## Where a grade sits in the published `characteristic_bands` legend, ascending — `-1` for a name the
## legend does not carry. **The legend is the sim's, and this is a lookup in it rather than a table of
## grade names typed here**: a client-side copy would disagree with the sim the day a band is renamed.
func _grade_rung(grade: String, payload: Dictionary) -> int:
	if grade == "":
		return -1
	var legend: Array = payload.get(PAYLOAD_BAND_LEGEND, [])
	for i in range(legend.size()):
		if not (legend[i] is Dictionary):
			continue
		if String((legend[i] as Dictionary).get(HudCraftingVocab.BAND_LEGEND_NAME_KEY, "")) == grade:
			return i
	return -1

## **THE CHIP'S TINT IS THE RUNG'S POSITION IN THE LEGEND, never a match on its name.** The last rung
## is the best work the ladder has, the one below it is good work, the first is the bottom of it, and
## anything between stays quiet — so a fifth band added sim-side lands in the quiet middle instead of
## rendering every chip neutral, which is what a `{"excellent": HEALTHY}` table here would do.
func _grade_color(grade: String, payload: Dictionary) -> Color:
	var legend: Array = payload.get(PAYLOAD_BAND_LEGEND, [])
	var rung := _grade_rung(grade, payload)
	var top := legend.size() - 1
	if rung == top:
		return HudCraftingVocab.OWNED_GRADE_TOP_COLOR
	if rung == top - 1:
		return HudCraftingVocab.OWNED_GRADE_HIGH_COLOR
	if rung == 0:
		return HudCraftingVocab.OWNED_GRADE_LOW_COLOR
	return HudCraftingVocab.OWNED_GRADE_MID_COLOR

## **WHAT REBUILDING COSTS, WITH THE SHORTFALL MARKED.** The amounts are the recipe's own inputs,
## except where the offer publishes a shortfall for that material — there the `required` figure is
## used, because it is already net of the bench tool's material efficiency and is the number the
## refusal beside it was computed against. A short material is tinted so the eye finds it without
## reading the button.
##
## **A STOCK RECIPE'S YIELD IS THIS CELL'S SECOND LINE — `4 wood · 0.5 hide` over `→ 1 hurdles`.** It
## hung in the Owned cell until the arrow was reported as meaningless, which it was: `→ 1 hurdles`
## alone in a cell names a relation with nothing on its left. Here the inputs ARE the left-hand side,
## which is the only place in the panel where an arrow reads. It renders on a MATERIAL output and on
## no other — a kit recipe's output is the row's own name, and an arrow back at the title says nothing.
##
## **THE SECOND LINE IS DELIBERATE, NOT A WRAP**, which is why the cell is a VBox of the inputs' flow
## and the yield rather than one flow holding both. The shipped two-input `hurdles` costs about 157px
## at `COST_FONT_SIZE` against a `COLUMN_COST_WIDTH` of 140, so appending the yield to the flow put the
## arrow alone at the head of a wrapped line — and any width that fixed that breaks again on a
## three-input recipe, while widening the cost column would steal from the Item column on EVERY row to
## pay for a fact only stock rows carry. Stacked, the inputs sit directly above the arrow, which is the
## left-hand side moving the yield here was for.
func _build_cost_cell(offer: Dictionary, payload: Dictionary) -> Control:
	var recipe := _recipe_of(String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, "")), payload)
	var shortfalls := {}
	for shortfall_variant in offer.get(HudCraftingVocab.OFFER_SHORTFALLS_KEY, []):
		if shortfall_variant is Dictionary:
			var shortfall: Dictionary = shortfall_variant
			shortfalls[String(shortfall.get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, ""))] = shortfall
	var cell := VBoxContainer.new()
	cell.add_theme_constant_override("separation", 0)
	var flow := HFlowContainer.new()
	var inputs: Array = recipe.get(HudCraftingVocab.RECIPE_INPUTS_KEY, [])
	var yielded := _stock_output(recipe)
	if inputs.is_empty():
		return _empty_cell()
	cell.add_child(flow)
	for i in range(inputs.size()):
		if not (inputs[i] is Dictionary):
			continue
		var input: Dictionary = inputs[i]
		var material_id := String(input.get(HudCraftingVocab.RECIPE_INPUT_MATERIAL_ID_KEY, ""))
		var amount := float(input.get(HudCraftingVocab.RECIPE_INPUT_AMOUNT_KEY, 0.0))
		var short: bool = shortfalls.has(material_id)
		if short:
			amount = float((shortfalls[material_id] as Dictionary).get(
				HudCraftingVocab.SHORTFALL_REQUIRED_KEY, amount))
		var clause := Label.new()
		clause.text = HudCraftingVocab.COST_CLAUSE_FORMAT % [_amount_text(amount), material_id]
		if i < inputs.size() - 1:
			clause.text += HudCraftingVocab.COST_SEPARATOR
		clause.add_theme_font_size_override("font_size", HudCraftingVocab.COST_FONT_SIZE)
		clause.add_theme_color_override("font_color", HudStyle.DANGER if short else HudStyle.INK_DIM)
		flow.add_child(clause)
	# The yield is a SEPARATE label under the flow rather than another clause in it, and it carries no
	# ` · `: the arrow is its own separator, and its own line keeps it under the inputs it points out
	# of instead of wherever the flow's wrap happens to leave it.
	if not yielded.is_empty():
		var made := Label.new()
		made.text = HudCraftingVocab.COST_YIELD_FORMAT % [
			_amount_text(float(yielded.get(HudCraftingVocab.RECIPE_OUTPUT_AMOUNT_KEY, 0.0))),
			String(yielded.get(HudCraftingVocab.RECIPE_OUTPUT_MATERIAL_ID_KEY, ""))]
		made.add_theme_font_size_override("font_size", HudCraftingVocab.COST_FONT_SIZE)
		made.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		_clip_label(made, _col_w(HudCraftingVocab.COLUMN_COST_WIDTH))
		cell.add_child(made)
	return cell

## **MAKE QUEUES AN ORDER OF ONE, AND A REFUSAL NAMES ITS NUMBER.** On a single-recipe row the button
## adds that recipe to the bench's queue at once and leaves the crew to the stepper; on a row with
## several it opens the picker under the row instead (`_toggle_picker`), because the recipe cannot be
## changed once the build starts. The button is LIVE when ANY of the row's recipes can be made — the
## suggested one may be the one that cannot — **and it stays live on a row already queued or on the
## bench**: another press is another order, which is what a queue is for.
## Under it, the suggested offer's `reason` VERBATIM in the tint its published `severity` picked —
## *"Short 4.9 bone"*, never *"cannot craft"*, and never a sentence composed here.
##
## **On a shrug row (`shrug`) only the REASON wears the dim; the button stays at full strength**, so
## its enabled/disabled state reads truthfully — a faded button is indistinguishable from a disabled one.
func _build_action_cell(ledger_row: Dictionary, shrug: bool) -> Control:
	var offer: Dictionary = ledger_row["offer"]
	var offers: Array = ledger_row["offers"]
	var key := String(ledger_row["key"])
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_BEGIN
	column.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var button := Button.new()
	button.text = HudCraftingVocab.MAKE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.disabled = not _row_queueable(ledger_row)
	# Found by IDENTITY, valued the row key — every row's button wears the same face.
	button.set_meta(HudCraftingVocab.MAKE_BUTTON_META, key)
	if not button.disabled:
		if offers.size() == 1:
			var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
			button.pressed.connect(func() -> void:
				enqueue_requested.emit(recipe_id, HudCraftingVocab.MAKE_ORDER_COUNT))
		else:
			button.pressed.connect(func() -> void: _toggle_picker(key))
	column.add_child(button)

	var reason := String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, ""))
	if reason != "":
		var why := Label.new()
		why.text = reason
		why.add_theme_font_size_override("font_size", HudCraftingVocab.REASON_FONT_SIZE)
		why.add_theme_color_override("font_color", HudCraftingVocab.REASON_COLORS.get(
			String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
			HudCraftingVocab.REASON_COLOR_QUIET))
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		why.custom_minimum_size = Vector2(_col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH), 0.0)
		_clip_label(why, _col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH))
		if shrug:
			_dim_shrug(why)
		column.add_child(why)
	return column

# ---- an item's recipes: the link, the popup, the Make picker ----------------

## **THE `N recipes` LINK** — flat, underlined, in the signal ink, under the item's name. It fires on
## the PRESS rather than the release so that a press which has just closed the popup can be recognised
## as the same click (`_on_recipes_link`).
func _build_recipes_link(key: String, recipe_count: int) -> LinkButton:
	var link := LinkButton.new()
	link.text = HudCraftingVocab.RECIPES_LINK_FORMAT % recipe_count
	link.underline = LinkButton.UNDERLINE_MODE_ALWAYS
	link.focus_mode = Control.FOCUS_NONE
	link.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.add_theme_font_size_override("font_size", HudCraftingVocab.RECIPES_LINK_FONT_SIZE)
	link.add_theme_color_override("font_color", HudStyle.SIGNAL)
	link.add_theme_color_override("font_hover_color", HudStyle.INK)
	link.add_theme_color_override("font_pressed_color", HudStyle.INK)
	link.set_meta(HudCraftingVocab.RECIPES_LINK_META, key)
	link.pressed.connect(func() -> void: _on_recipes_link(key, link))
	if key == _popup_row:
		_popup_anchor = link
	return link

## Open the row's popup, or close it when it is already the open one. **One popup at a time**, so
## opening another row's simply moves it.
func _on_recipes_link(key: String, link: Control) -> void:
	if _popup_row == key:
		_close_recipes_popup()
		return
	# The press that closed this very popup a moment ago, arriving at its own link: a toggle, not a
	# request to open it again.
	if _popup_closed_row == key and _popup_closed_frame == Engine.get_process_frames():
		return
	_popup_row = key
	_popup_anchor = link
	_sync_recipes_popup()

func _close_recipes_popup() -> void:
	if _popup_row == NO_ROW:
		return
	_popup_closed_row = _popup_row
	_popup_closed_frame = Engine.get_process_frames()
	_popup_row = NO_ROW
	_popup_anchor = null
	if _recipes_popup != null and _recipes_popup.visible:
		_recipes_popup.hide()
	if _recipes_popup_body != null:
		# Emptied rather than left behind a hidden Window, so nothing a closed popup said can be found
		# by a search of this panel.
		HudWidgets.clear_children(_recipes_popup_body)

## A click outside the popup or `Esc` closed it — the Window's own behaviour, converging on the same
## teardown as the link's second click.
func _on_recipes_popup_hidden() -> void:
	_close_recipes_popup()

## Fill the popup from the payload and hang it under its link. Called on open and after every refit, so
## a turn tick restates the numbers under a popup the player is reading and the popup follows its link.
func _sync_recipes_popup() -> void:
	if _popup_row == NO_ROW:
		return
	var row := _row_in(_payload, _popup_row)
	if row.is_empty() or _popup_anchor == null or not is_instance_valid(_popup_anchor):
		_close_recipes_popup()
		return
	var popup := _ensure_recipes_popup()
	HudWidgets.clear_children(_recipes_popup_body)
	_fill_recipes_popup(row, _payload)
	var xform := _popup_anchor.get_screen_transform()
	var below := Vector2i(xform * Vector2(0.0, _popup_anchor.size.y + HudCraftingVocab.RECIPES_POPUP_GAP))
	if popup.visible:
		# Already up: restated in place, so a refit does not hide and re-show it.
		popup.position = below
		popup.reset_size()
	else:
		popup.popup(Rect2i(below, Vector2i.ZERO))

## The popup itself: ONE `PopupPanel`, built on first use and kept. A Window, so it cannot change the
## ledger's height — the reason a comparison table can open over the rows without pushing them.
func _ensure_recipes_popup() -> PopupPanel:
	if _recipes_popup != null and is_instance_valid(_recipes_popup):
		return _recipes_popup
	var popup := PopupPanel.new()
	popup.name = "RecipesPopup"
	popup.add_theme_stylebox_override("panel", HudStyle.popup_panel_stylebox())
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", HudCraftingVocab.RECIPES_POPUP_ROW_SEPARATION)
	body.set_meta(HudCraftingVocab.RECIPES_POPUP_META, true)
	popup.add_child(body)
	popup.popup_hide.connect(_on_recipes_popup_hidden)
	add_child(popup)
	_recipes_popup = popup
	_recipes_popup_body = body
	return popup

## **ONE LINE PER RECIPE, AND AN OWNED COLUMN ONLY WHERE A COUNT PER RECIPE EXISTS.** The columns are
## Recipe · Costs · Makes · Lasts, plus Owned when some offer in the row carries a real `ownedAtTier`.
## When every offer carries `OWNED_AT_TIER_UNATTRIBUTED` — the substitutes, which make one item at one
## tier — the column is left out rather than filled with dashes: the row's own Owned cell already says
## how many the band holds, and restating that total per recipe would claim the recipes made them.
func _fill_recipes_popup(row: Dictionary, payload: Dictionary) -> void:
	var offers: Array = row["offers"]
	var title := Label.new()
	title.text = (HudCraftingVocab.RECIPES_POPUP_TITLE_FORMAT % [
		String((row["offer"] as Dictionary).get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, "")),
		offers.size()]).to_upper()
	title.add_theme_font_size_override("font_size", HudCraftingVocab.RECIPES_POPUP_TITLE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	_recipes_popup_body.add_child(title)

	var show_owned := false
	for offer in offers:
		if int((offer as Dictionary).get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY,
				HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED)) != HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED:
			show_owned = true
	var heads: Array[String] = [HudCraftingVocab.RECIPES_COLUMN_RECIPE,
		HudCraftingVocab.RECIPES_COLUMN_COST, HudCraftingVocab.RECIPES_COLUMN_MAKES,
		HudCraftingVocab.RECIPES_COLUMN_LASTS]
	if show_owned:
		heads.append(HudCraftingVocab.RECIPES_COLUMN_OWNED)

	var grid := GridContainer.new()
	grid.columns = heads.size()
	grid.add_theme_constant_override("h_separation", HudCraftingVocab.RECIPES_POPUP_COLUMN_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudCraftingVocab.RECIPES_POPUP_ROW_SEPARATION)
	for head in heads:
		var head_label := _popup_text(head.to_upper(), HudStyle.INK_FAINT,
			HudCraftingVocab.RECIPES_POPUP_HEAD_FONT_SIZE)
		head_label.set_meta(HudCraftingVocab.RECIPES_POPUP_COLUMN_META, head)
		grid.add_child(head_label)
	for offer_variant in offers:
		var offer: Dictionary = offer_variant
		var cost := _build_cost_cell(offer, payload)
		cost.custom_minimum_size = Vector2(HudCraftingVocab.RECIPE_COST_WIDTH, 0.0)
		var cells: Array[Control] = [
			_popup_text(String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, "")), HudStyle.INK,
				HudCraftingVocab.RECIPES_POPUP_CELL_FONT_SIZE),
			cost,
			_popup_makes_cell(offer, payload),
			_popup_text(String(offer.get(HudCraftingVocab.OFFER_LASTS_KEY, "")), HudStyle.INK_DIM,
				HudCraftingVocab.RECIPES_POPUP_CELL_FONT_SIZE),
		]
		if show_owned:
			var owned := int(offer.get(HudCraftingVocab.OFFER_OWNED_AT_TIER_KEY,
				HudCraftingVocab.OWNED_AT_TIER_UNATTRIBUTED))
			cells.append(_popup_text(HudCraftingVocab.OWNED_COUNT_FORMAT % owned if owned > 0
					else HudCraftingVocab.RECIPES_OWNED_NONE, HudStyle.INK,
				HudCraftingVocab.RECIPES_POPUP_CELL_FONT_SIZE))
		for i in range(cells.size()):
			cells[i].set_meta(HudCraftingVocab.RECIPES_POPUP_COLUMN_META, heads[i])
			grid.add_child(cells[i])
	_recipes_popup_body.add_child(grid)

## A recipe's Makes cell: the grade chip — the SAME chip the Owned cell draws, tinted by the grade's
## place in the published legend — and then what it makes. A grade the legend does not carry draws no
## chip, exactly as in the Owned cell.
func _popup_makes_cell(offer: Dictionary, payload: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var grade := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_GRADE_KEY, ""))
	if _grade_rung(grade, payload) >= 0:
		line.add_child(_chip(grade, _grade_color(grade, payload), HudCraftingVocab.OWNED_CHIP_FONT_SIZE))
	line.add_child(_popup_text(String(offer.get(HudCraftingVocab.OFFER_MAKES_KEY, "")), HudStyle.INK_DIM,
		HudCraftingVocab.RECIPES_POPUP_CELL_FONT_SIZE))
	return line

func _popup_text(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

## Open the picker under a row, or close it when it is the open one — Make pressed twice is a change of
## mind. **One picker at a time**, and opening one closes the popup: the picker is where the choice is
## made, so a comparison table left hanging over it would only cover it.
func _toggle_picker(key: String) -> void:
	if _picker_row == key and not _picker_in_suggestions:
		_reset_picker()
	else:
		_open_picker(key, HudCraftingVocab.MAKE_ORDER_COUNT, false)
	if not _payload.is_empty():
		render(_payload)

## **THE SAME PICKER, OPENED FROM A SUGGESTION** — drawn under the suggestion row, and Start queues the
## suggestion's WHOLE count. Queue pressed again on the same suggestion is a change of mind and closes it.
func _toggle_suggestion_picker(item_id: String, count: int) -> void:
	if _picker_row == item_id and _picker_in_suggestions:
		_reset_picker()
	else:
		_open_picker(item_id, count, true)
	if not _payload.is_empty():
		render(_payload)

func _open_picker(key: String, count: int, in_suggestions: bool) -> void:
	_picker_row = key
	_picker_count = count
	_picker_in_suggestions = in_suggestions
	_picker_choice = _default_choice(_row_in(_payload, key))
	_reset_kit_picker()
	_close_recipes_popup()

## No picker open. One place, so the four members cannot be cleared out of step.
func _reset_picker() -> void:
	_picker_row = NO_ROW
	_picker_choice = ""
	_picker_count = HudCraftingVocab.MAKE_ORDER_COUNT
	_picker_in_suggestions = false

## Cancel closes whichever picker is open, from either list.
func _cancel_picker() -> void:
	_reset_picker()
	if not _payload.is_empty():
		render(_payload)

## **THE MAKE PICKER**, spanning the ledger under its row. One radio line per recipe — its label, its
## cost, and either what it makes or, when it is not queueable, the sim's own reason with the radio
## DISABLED. The footer says the recipe is fixed once the build starts, and Start sends the CHOSEN
## recipe, which is the only way a row's non-suggested recipe ever reaches the bench.
func _build_make_picker(row: Dictionary, payload: Dictionary) -> Control:
	var key := String(row["key"])
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_bottom", HudCraftingVocab.PICKER_MARGIN_BOTTOM)
	host.set_meta(HudCraftingVocab.PICKER_META, key)
	var box := PanelContainer.new()
	var style := HudStyle.readout_stylebox()
	style.border_color = HudStyle.SIGNAL_DEEP
	style.set_border_width_all(HudCraftingVocab.PICKER_BORDER_WIDTH)
	style.content_margin_left = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_right = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_top = HudCraftingVocab.PICKER_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.PICKER_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	host.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	box.add_child(column)

	var heading := _popup_text(HudCraftingVocab.PICKER_HEADING_FORMAT % String(
		(row["offer"] as Dictionary).get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, "")), HudStyle.INK,
		HudCraftingVocab.PICKER_HEADING_FONT_SIZE)
	column.add_child(heading)

	var group := ButtonGroup.new()
	for offer in row["offers"]:
		column.add_child(_build_picker_option(offer, group, payload))

	column.add_child(_rule(HudStyle.LINE_SOFT))
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	var note := _popup_text(HudCraftingVocab.PICKER_LOCK_NOTE, HudStyle.INK_FAINT,
		HudCraftingVocab.PICKER_NOTE_FONT_SIZE)
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(note)
	var cancel := Button.new()
	cancel.text = HudCraftingVocab.PICKER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(cancel, "ghost")
	cancel.set_meta(HudCraftingVocab.PICKER_CANCEL_META, key)
	cancel.pressed.connect(func() -> void: _cancel_picker())
	footer.add_child(cancel)
	var start := Button.new()
	start.text = HudCraftingVocab.PICKER_START
	start.focus_mode = Control.FOCUS_NONE
	start.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(start, "primary")
	start.disabled = _picker_choice == ""
	start.set_meta(HudCraftingVocab.PICKER_START_META, key)
	start.pressed.connect(func() -> void: _start_chosen_recipe())
	footer.add_child(start)
	column.add_child(footer)
	return host

## One recipe as a radio line. The radio is DISABLED when the recipe is not `queueable` (a craft is
## unlearned), and its line then states the sim's reason where a queueable one states what it makes.
func _build_picker_option(offer: Dictionary, group: ButtonGroup, payload: Dictionary) -> Control:
	var recipe_id := String(offer.get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	var available := bool(offer.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	var radio := CheckBox.new()
	radio.text = String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, ""))
	radio.button_group = group
	radio.focus_mode = Control.FOCUS_NONE
	radio.custom_minimum_size = Vector2(HudCraftingVocab.PICKER_LABEL_WIDTH, 0.0)
	radio.add_theme_font_size_override("font_size", HudCraftingVocab.PICKER_OPTION_FONT_SIZE)
	HudStyle.apply_radio(radio)
	# Set BEFORE the handler is connected, so restating the choice on a rebuild is not a pick.
	radio.button_pressed = recipe_id == _picker_choice
	radio.disabled = not available
	radio.set_meta(HudCraftingVocab.PICKER_OPTION_META, recipe_id)
	radio.toggled.connect(func(on: bool) -> void:
		if on:
			_picker_choice = recipe_id)
	line.add_child(radio)

	var cost := _build_cost_cell(offer, payload)
	cost.custom_minimum_size = Vector2(HudCraftingVocab.RECIPE_COST_WIDTH, 0.0)
	line.add_child(cost)

	var summary: Label
	if available:
		summary = _popup_text(_picker_summary(offer), HudStyle.INK_FAINT,
			HudCraftingVocab.PICKER_OPTION_FONT_SIZE)
	else:
		summary = _popup_text(String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, "")),
			HudCraftingVocab.REASON_COLORS.get(String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, "")),
				HudCraftingVocab.REASON_COLOR_QUIET), HudCraftingVocab.PICKER_OPTION_FONT_SIZE)
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	line.add_child(summary)
	return line

## `<grade> · <makes> · lasts <lasts>`, each clause present only when the sim published it — a recipe
## resolving no grade leads with what it makes.
func _picker_summary(offer: Dictionary) -> String:
	var parts: Array[String] = []
	var grade := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_GRADE_KEY, ""))
	if grade != "":
		parts.append(grade)
	var makes := String(offer.get(HudCraftingVocab.OFFER_MAKES_KEY, ""))
	if makes != "":
		parts.append(makes)
	var lasts := String(offer.get(HudCraftingVocab.OFFER_LASTS_KEY, ""))
	if lasts != "":
		parts.append(HudCraftingVocab.PICKER_LASTS_FORMAT % lasts)
	return HudCraftingVocab.PICKER_SUMMARY_SEPARATOR.join(parts)

## **START QUEUES THE CHOSEN RECIPE AND CLOSES THE PICKER.** `bench_enqueue` with the recipe the radio
## names and the count the picker was opened with — one from a ledger row's Make, the suggestion's whole
## count from its Queue — which is the same command the single-recipe buttons send; the picker only
## decides which recipe.
func _start_chosen_recipe() -> void:
	var chosen := _picker_choice
	var count := _picker_count
	_reset_picker()
	if chosen != "":
		enqueue_requested.emit(chosen, count)
	if not _payload.is_empty():
		render(_payload)

# ---- a whole kit as ONE bench order (issue #780) -----------------------------------------------------

## **THE PICKER'S ARITHMETIC IS EXACT ARITHMETIC OVER PUBLISHED TERMS** — the estimate precedent
## (`crafting-panel.md`): `have`, `queued`, `workers_per_unit`, each recipe's `output_per_pass` and its
## per-pass `inputs` (the bench's material efficiency already applied) and the band's `materials_free`
## are all the sim's, and nothing here is a guess. The order the picker sends carries the COUNTS it
## showed, so what the player ordered is what he saw.

## The band's orderable kits, config order, ignoring anything that is not a row.
func _kit_needs_of(band: Dictionary) -> Array:
	var needs: Array = []
	for need_variant in band.get(HudCraftingVocab.BAND_KIT_NEEDS_KEY, []):
		if need_variant is Dictionary:
			needs.append(need_variant)
	return needs

func _kit_need_in(band: Dictionary, kit_id: String) -> Dictionary:
	for need in _kit_needs_of(band):
		if String((need as Dictionary).get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, "")) == kit_id:
			return need
	return {}

## The kit's own words: the sim's `display_name`, or the id of a kit the catalogue never named.
func _kit_name(need: Dictionary, fallback_id: String = "") -> String:
	var named := String(need.get(HudCraftingVocab.KIT_NEED_DISPLAY_NAME_KEY, ""))
	if named != "":
		return named
	return String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, fallback_id))

func _kit_job_words(need: Dictionary) -> Dictionary:
	var jobs: Array = need.get(HudCraftingVocab.KIT_NEED_JOBS_KEY, [])
	if jobs.size() != 1:
		return HudCraftingVocab.KIT_MULTI_JOB_WORDS
	var job := String(jobs[0])
	var words: Dictionary = HudCraftingVocab.KIT_JOB_WORDS.get(job, HudCraftingVocab.KIT_MULTI_JOB_WORDS)
	var reused := _job_crew_noun(job)
	if reused == "":
		return words
	var merged := words.duplicate()
	merged[HudCraftingVocab.KIT_JOB_NOUN_KEY] = reused.to_lower()
	return merged

## How many people one unit of the item serves; never below one.
func _kit_workers_per_unit(item: Dictionary) -> int:
	return maxi(int(item.get(HudCraftingVocab.KIT_ITEM_WORKERS_PER_UNIT_KEY, 1)), 1)

## **WHAT A KIT ITEM IS CLAIMED FOR, IN PEOPLE, AND HOW MANY OF THOSE ARE EQUIPPED** (`claimed` is the
## sim's: units actually claimed by rows, pools, sites and queued builds on this kit). The headcount on
## the kit's jobs is NOT the need — a job counts everyone on it against every kit it could use, which
## read `6 hunters without traps` while no row used traps. `{}` for an item nothing claims.
##
## **TWO READINGS, DELIBERATELY APART.** `need` / `equipped` are the CLAIM against what is held
## (`ceil(claimed) x workers_per_unit`) and drive the shortage logic: a row held at 0 workers still asks
## one head, so the claim is right to count it. `people` / `people_equipped` are the HEADS on the kit's
## work, for the `N of M` cell and the `All N ...` line: a take row counts its `workers` and the heads its
## `kit_toe` line says it holds, and a row nobody works counts nothing. A claim no take row accounts for
## (pools, builds, upkeep - the wire states their units, not their heads) keeps the claim reading.
func _kit_item_claim(item: Dictionary, band: Dictionary, kit_id: String) -> Dictionary:
	var claimed := float(item.get(HudCraftingVocab.KIT_ITEM_CLAIMED_KEY, 0.0))
	if claimed < HudCraftingVocab.KIT_CLAIMED_MIN:
		return {}
	var per_unit := _kit_workers_per_unit(item)
	var need := ceili(claimed - HudCraftingVocab.KIT_CLAIMED_MIN) * per_unit
	var held := int(item.get(HudCraftingVocab.KIT_ITEM_HAVE_KEY, 0)) * per_unit

	var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
	var row_heads := 0
	var row_held := 0
	var row_units := 0.0
	for row_variant in band.get(HudCraftingVocab.BAND_LABOR_ASSIGNMENTS_KEY, []):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var row_kit := String(row.get(HudCraftingVocab.ASSIGNMENT_KIT_ID_KEY, ""))
		if row_kit != "" and row_kit != kit_id:
			continue
		for line_variant in row.get(HudCraftingVocab.ASSIGNMENT_KIT_TOE_KEY, []):
			if not (line_variant is Dictionary):
				continue
			var line: Dictionary = line_variant
			if String(line.get(HudCraftingVocab.TOE_ITEM_ID_KEY, "")) != item_id:
				continue
			row_units += float(line.get(HudCraftingVocab.TOE_REQUIRED_KEY, 0.0))
			var crew := maxi(int(row.get(HudCraftingVocab.ASSIGNMENT_WORKERS_KEY, 0)), 0)
			var filled_heads := ceili(float(line.get(HudCraftingVocab.TOE_FILLED_KEY, 0.0)) * per_unit
				- HudCraftingVocab.KIT_CLAIMED_MIN)
			row_heads += crew
			row_held += mini(crew, filled_heads)
	var other_units := maxf(claimed - row_units, 0.0)
	var other_need := 0
	if other_units >= HudCraftingVocab.KIT_CLAIMED_MIN:
		other_need = ceili(other_units - HudCraftingVocab.KIT_CLAIMED_MIN) * per_unit
	var other_held := mini(maxi(held - row_held, 0), other_need)
	return {"need": need, "equipped": mini(held, need),
		"people": row_heads + other_need, "people_equipped": row_held + other_held}

## The ledger rows by row key (an equipment item's key IS its item id).
func _rows_by_key(band: Dictionary, payload: Dictionary) -> Dictionary:
	var by_key := {}
	for row in _ledger_rows(band, payload):
		by_key[String(row["key"])] = row
	return by_key

## `materials_free` as `{material_id: amount}` — what the queue's claims leave over.
func _materials_free_of(band: Dictionary) -> Dictionary:
	var free := {}
	for entry_variant in band.get(HudCraftingVocab.BAND_MATERIALS_FREE_KEY, []):
		if entry_variant is Dictionary:
			var entry: Dictionary = entry_variant
			free[String(entry.get(HudCraftingVocab.MATERIAL_AMOUNT_MATERIAL_ID_KEY, ""))] = float(
				entry.get(HudCraftingVocab.MATERIAL_AMOUNT_AMOUNT_KEY, 0.0))
	return free

## A recipe's inputs as `[[material_id, amount], …]`, one pair per material in first-seen order.
func _kit_input_pairs(inputs: Variant) -> Array:
	var pairs: Array = []
	var slot := {}
	if not (inputs is Array):
		return pairs
	for input_variant in inputs:
		if not (input_variant is Dictionary):
			continue
		var input: Dictionary = input_variant
		var material := String(input.get(HudCraftingVocab.MATERIAL_AMOUNT_MATERIAL_ID_KEY, ""))
		var amount := float(input.get(HudCraftingVocab.MATERIAL_AMOUNT_AMOUNT_KEY, 0.0))
		if slot.has(material):
			(pairs[int(slot[material])] as Array)[1] = float((pairs[int(slot[material])] as Array)[1]) + amount
		else:
			slot[material] = pairs.size()
			pairs.append([material, amount])
	return pairs

## The recipes of a kit item the player may QUEUE — `queueable` on the item's `craftOffers`, the server's
## own enqueue test — as `[{recipe_id, label, output_per_pass, inputs}]`, kit-need order.
func _kit_item_choices(item: Dictionary, row: Dictionary) -> Array:
	var offers_by_recipe := {}
	for offer_variant in row.get("offers", []):
		if offer_variant is Dictionary:
			offers_by_recipe[String((offer_variant as Dictionary).get(
				HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))] = offer_variant
	var choices: Array = []
	for recipe_variant in item.get(HudCraftingVocab.KIT_ITEM_RECIPES_KEY, []):
		if not (recipe_variant is Dictionary):
			continue
		var recipe: Dictionary = recipe_variant
		var recipe_id := String(recipe.get(HudCraftingVocab.KIT_RECIPE_ID_KEY, ""))
		var offer: Dictionary = offers_by_recipe.get(recipe_id, {})
		if offer.is_empty() or not bool(offer.get(HudCraftingVocab.OFFER_QUEUEABLE_KEY, false)):
			continue
		choices.append({
			"recipe_id": recipe_id,
			"label": String(offer.get(HudCraftingVocab.OFFER_RECIPE_LABEL_KEY, "")),
			"output_per_pass": float(recipe.get(HudCraftingVocab.KIT_RECIPE_OUTPUT_PER_PASS_KEY, 0.0)),
			"inputs": _kit_input_pairs(recipe.get(HudCraftingVocab.KIT_RECIPE_INPUTS_KEY, [])),
		})
	return choices

## **THE RECIPE AN ITEM IS MADE WITH**: the player's pick while it is still queueable, else the offer the
## sim marked `suggested`, else the first queueable one.
func _kit_chosen_recipe(item_id: String, choices: Array, row: Dictionary) -> String:
	var picked := String(_kit_recipes.get(item_id, ""))
	var suggested := String((row.get("offer", {}) as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
	for wanted in [picked, suggested]:
		if wanted == "":
			continue
		for choice in choices:
			if String((choice as Dictionary)["recipe_id"]) == wanted:
				return wanted
	return String((choices[0] as Dictionary)["recipe_id"]) if not choices.is_empty() else ""

## **THE PICKER'S WHOLE ANSWER FOR ONE KIT AT ONE COUNT OF KITS** — a kit order is a COUNT OF KITS, so every
## item is made `kits` times over and nothing about what the band already holds or has queued nets it
## down. Per item the units the band owns (the Gear cell's own reading), the recipe it is made with, and
## for the kit the items × kits the order queues and the materials the picked recipes' passes overdraw
## (`passes = ceil(kits / output_per_pass)`, `need[m] = Σ passes × amount` against `materials_free`).
## **NEED NEVER CAPS THE ORDER OR DISABLES START**: the one thing that does is an item with no queueable
## recipe, which the sim refuses. Pure over the payload, so the rendered picker and its Start agree.
func _kit_plan(need: Dictionary, rows: Dictionary, free: Dictionary, kits: int,
		owned_by_item: Dictionary) -> Dictionary:
	var items: Array = []
	var recipe_ids: Array = []
	var startable := true
	var needed := {}
	var material_order: Array = []
	for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
		if not (item_variant is Dictionary):
			continue
		var item: Dictionary = item_variant
		var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
		var row: Dictionary = rows.get(item_id, {})
		var choices := _kit_item_choices(item, row)
		var chosen := ""
		var reason := ""
		var severity := ""
		if choices.is_empty():
			startable = false
			var offer: Dictionary = row.get("offer", {})
			reason = String(offer.get(HudCraftingVocab.OFFER_REASON_KEY, ""))
			severity = String(offer.get(HudCraftingVocab.OFFER_SEVERITY_KEY, ""))
		else:
			chosen = _kit_chosen_recipe(item_id, choices, row)
			recipe_ids.append(chosen)
			for choice in choices:
				if String((choice as Dictionary)["recipe_id"]) != chosen:
					continue
				var yielded := float((choice as Dictionary)["output_per_pass"])
				if yielded <= 0.0:
					yielded = HudCraftingVocab.KIT_DEFAULT_OUTPUT_PER_PASS
				var passes := ceili(float(kits) / yielded)
				for pair in (choice as Dictionary)["inputs"]:
					var material := String((pair as Array)[0])
					if not needed.has(material):
						needed[material] = 0.0
						material_order.append(material)
					needed[material] = float(needed[material]) + float(passes) * float((pair as Array)[1])
		var owned := 0
		for batch_variant in owned_by_item.get(item_id, []):
			if batch_variant is Dictionary:
				owned += int((batch_variant as Dictionary).get(HudCraftingVocab.EQUIPMENT_COUNT_KEY, 0))
		items.append({
			"item_id": item_id,
			"name": _suggestion_item_name(item_id, row),
			"owned": owned,
			"choices": choices,
			"chosen": chosen,
			"reason": reason,
			"severity": severity,
		})
	var short: Array = []
	for material in material_order:
		var shortage := float(needed[material]) - float(free.get(material, 0.0))
		if shortage > HudCraftingVocab.KIT_SHORT_EPSILON:
			short.append([String(material), shortage])
	return {"items": items, "recipe_ids": recipe_ids, "short": short, "kits": kits,
		"queued_items": items.size() * kits, "startable": startable}

## Open a kit's picker (at one kit) or close it when it is the open one.
func _toggle_kit_picker(kit_id: String) -> void:
	if _kit_picker == kit_id:
		_reset_kit_picker()
	else:
		_reset_picker()
		_close_recipes_popup()
		_kit_picker = kit_id
		_kit_recipes = {}
		_kit_count = HudCraftingVocab.KIT_COUNT_MIN
	if not _payload.is_empty():
		render(_payload)

func _reset_kit_picker() -> void:
	_kit_picker = NO_ROW
	_kit_count = HudCraftingVocab.KIT_COUNT_MIN
	_kit_recipes = {}

func _step_kit_count(delta: int) -> void:
	_kit_count = maxi(_kit_count + delta, HudCraftingVocab.KIT_COUNT_MIN)
	if not _payload.is_empty():
		render(_payload)

func _pick_kit_recipe(item_id: String, recipe_id: String) -> void:
	_kit_recipes[item_id] = recipe_id
	if not _payload.is_empty():
		render(_payload)

func _cancel_kit_picker() -> void:
	_reset_kit_picker()
	if not _payload.is_empty():
		render(_payload)

## **START SENDS ONE ORDER FOR THE WHOLE KIT**: the count of kits and one recipe per item.
func _start_kit_order(kit_id: String, kits: int, recipe_ids: Array) -> void:
	_reset_kit_picker()
	if not recipe_ids.is_empty():
		kit_enqueue_requested.emit(kit_id, kits, recipe_ids)
	if not _payload.is_empty():
		render(_payload)

## The KITS group: a head, then one row per kit in config order, the open kit's picker directly under it.
func _add_kits_section(table: VBoxContainer, band: Dictionary, payload: Dictionary) -> void:
	var needs := _kit_needs_of(band)
	if needs.is_empty():
		return
	table.add_child(_build_group_head(HudCraftingVocab.KITS_HEAD))
	table.add_child(_rule(HudStyle.LINE))
	if _is_folded(HudCraftingVocab.KITS_HEAD):
		return
	var rows := _rows_by_key(band, payload)
	var free := _materials_free_of(band)
	var owned_by_item := _equipment_by_item(band)
	for need in needs:
		table.add_child(_build_kit_row(need, rows, band))
		if String((need as Dictionary).get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, "")) == _kit_picker:
			table.add_child(_build_kit_picker(need, rows, free, owned_by_item))
		table.add_child(_rule(HudStyle.LINE_SOFT))

## **ONE KIT, ONE ROW** — its name and the items it needs, what is equipped, one kit's rebuild cost and
## the one thing the player should do about it.
func _build_kit_row(need: Dictionary, rows: Dictionary, band: Dictionary) -> Control:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var words := _kit_job_words(need)
	var noun := String(words[HudCraftingVocab.KIT_JOB_NOUN_KEY])
	var items: Array = need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, [])

	# **THE OWNED CELL READS THE WEAKEST CLAIMED ITEM**: a hunter with spears and no sled is not equipped
	# for the kit, but only for what rows actually claim — `Y` is that claim rounded up, never the
	# headcount. An item nothing claims takes no part in it.
	var names: Array[String] = []
	var in_use := false
	var need_total := 0
	var equipped := 0
	# The HEADS on the weakest item's work - what the cell and the `All N` line print (see `_kit_item_claim`).
	var people_total := 0
	var people_equipped := 0
	var worst_deficit := -1
	var short_parts: Array[String] = []
	var any_uncovered := false
	for item_variant in items:
		var item: Dictionary = item_variant
		var item_id := String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, ""))
		var item_name := _suggestion_item_name(item_id, rows.get(item_id, {}))
		names.append(item_name)
		var claim := _kit_item_claim(item, band, kit_id)
		if claim.is_empty():
			continue
		in_use = true
		var claim_need := int(claim["need"])
		var claim_equipped := int(claim["equipped"])
		var deficit := claim_need - claim_equipped
		if deficit > worst_deficit or (deficit == worst_deficit and claim_need > need_total):
			worst_deficit = deficit
			need_total = claim_need
			equipped = claim_equipped
			people_total = int(claim["people"])
			people_equipped = int(claim["people_equipped"])
		var short := int(item.get(HudCraftingVocab.KIT_ITEM_SHORT_KEY, 0))
		if short > 0:
			var queued := int(item.get(HudCraftingVocab.KIT_ITEM_QUEUED_KEY, 0))
			var part := HudCraftingVocab.KIT_REASON_SHORT_FORMAT % [item_name, short]
			var finished := clampi(int(item.get(HudCraftingVocab.KIT_ITEM_FINISHED_KEY, 0)), 0, queued)
			var still_to_make := queued - finished
			if still_to_make > 0:
				part += HudCraftingVocab.KIT_REASON_COMING_FORMAT % still_to_make
			if finished > 0:
				part += HudCraftingVocab.KIT_REASON_FINISHED_FORMAT % finished
			short_parts.append(part)
			# A finished unit covers the gap too, so the ink rule reads the TOTAL `queued`.
			if queued < short:
				any_uncovered = true

	# **THREE STATES, AND ONLY THE SECOND IS A PROBLEM.** Nothing claims any item of the kit: quiet `Not
	# in use`, no `N without`. Something claimed and short: the missing units by item, red while any is
	# not on the bench's queue and dim once every gap is coming. Claimed and covered: `All N equipped`.
	var reason := ""
	var reason_ink := HudStyle.INK_FAINT
	if not in_use:
		reason = HudCraftingVocab.KIT_REASON_NOT_IN_USE
	elif not short_parts.is_empty():
		reason = HudCraftingVocab.KIT_REASON_SHORT_SEPARATOR.join(short_parts)
		reason_ink = HudStyle.DANGER if any_uncovered else HudStyle.INK_DIM
	elif people_total <= 0:
		# Claimed, covered, and nobody on it (a row held at 0 asks a head it never sends).
		reason = HudCraftingVocab.KIT_REASON_NOT_IN_USE
	else:
		var all_noun := String(words[HudCraftingVocab.KIT_JOB_ONE_KEY]) if people_total == 1 else noun
		reason = HudCraftingVocab.KIT_REASON_ALL_FORMAT % [people_total, all_noun]

	# --- the item cell
	var item_cell := VBoxContainer.new()
	item_cell.add_theme_constant_override("separation", 0)
	var name_label := Label.new()
	name_label.text = _kit_name(need)
	name_label.add_theme_font_size_override("font_size", HudCraftingVocab.ITEM_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	item_cell.add_child(name_label)
	var role_label := Label.new()
	role_label.text = HudCraftingVocab.KIT_ROLE_FORMAT % [
		HudCraftingVocab.KIT_ROLE_ITEM_SEPARATOR.join(names), noun]
	role_label.add_theme_font_size_override("font_size", HudCraftingVocab.ITEM_ROLE_FONT_SIZE)
	role_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	_clip_label(role_label, _item_wrap_width)
	item_cell.add_child(role_label)

	# --- the owned cell: `e of P` and a chip, or the pill that says nobody has it
	var owned := HBoxContainer.new()
	owned.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	owned.set_meta(HudCraftingVocab.KIT_OWNED_META, kit_id)
	var owned_says_not_used := people_equipped <= 0 and not (in_use and people_total > 0)
	if people_equipped > 0:
		var count_label := Label.new()
		count_label.text = HudCraftingVocab.KIT_OWNED_FORMAT % [people_equipped, people_total]
		count_label.add_theme_font_size_override("font_size", HudCraftingVocab.OWNED_COUNT_FONT_SIZE)
		count_label.add_theme_color_override("font_color", HudStyle.INK)
		owned.add_child(count_label)
		owned.add_child(_chip(HudCraftingVocab.KIT_OWNED_CHIP, HudCraftingVocab.OWNED_GRADE_MID_COLOR,
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE))
	elif in_use and people_total > 0:
		owned.add_child(_chip(HudCraftingVocab.KIT_NONE_EQUIPPED, HudStyle.DANGER,
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE))
	else:
		owned.add_child(_chip(HudCraftingVocab.KIT_NOT_USED, HudStyle.INK_FAINT,
			HudCraftingVocab.OWNED_CHIP_FONT_SIZE))

	# --- the cost cell: ONE kit, each item at its suggested recipe
	var cost := VBoxContainer.new()
	cost.add_theme_constant_override("separation", 0)
	cost.set_meta(HudCraftingVocab.KIT_COST_META, kit_id)
	cost.add_child(_cost_flow(_kit_rebuild_pairs(need, rows), HudCraftingVocab.COST_FONT_SIZE))
	var each := Label.new()
	each.text = HudCraftingVocab.KIT_COST_EACH
	each.add_theme_font_size_override("font_size", HudCraftingVocab.KIT_EACH_FONT_SIZE)
	each.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	_clip_label(each, _col_w(HudCraftingVocab.COLUMN_COST_WIDTH))
	cost.add_child(each)

	# --- the action cell: Make, and the reason beneath it
	var action := VBoxContainer.new()
	action.alignment = BoxContainer.ALIGNMENT_BEGIN
	action.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var make := Button.new()
	make.text = HudCraftingVocab.KIT_PICKER_OPEN_LABEL if kit_id == _kit_picker else HudCraftingVocab.MAKE_LABEL
	make.focus_mode = Control.FOCUS_NONE
	make.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(make, "primary")
	make.set_meta(HudCraftingVocab.KIT_MAKE_BUTTON_META, kit_id)
	make.pressed.connect(func() -> void: _toggle_kit_picker(kit_id))
	action.add_child(make)
	var why := Label.new()
	why.text = reason
	why.add_theme_font_size_override("font_size", HudCraftingVocab.REASON_FONT_SIZE)
	why.add_theme_color_override("font_color", reason_ink)
	why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	why.custom_minimum_size = Vector2(_col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH), 0.0)
	why.set_meta(HudCraftingVocab.KIT_REASON_META, kit_id)
	_clip_label(why, _col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH))
	# The Owned cell's `Not used` pill already says it, so the same fact is not repeated under Make.
	if not (owned_says_not_used and reason == HudCraftingVocab.KIT_REASON_NOT_IN_USE):
		action.add_child(why)
	else:
		why.free()

	# **THE DIM FALLS ON THE ROW'S INFORMATION, NEVER ITS CONTROLS** — the shrug's own rule: a faded Make
	# reads as a disabled one.

	var row := _ledger_row_container()
	row.set_meta(HudCraftingVocab.KIT_ROW_META, kit_id)
	row.add_child(_column_cell(item_cell, 0.0, true))
	row.add_child(_column_cell(owned, _col_w(HudCraftingVocab.COLUMN_OWNED_WIDTH), false))
	row.add_child(_column_cell(cost, _col_w(HudCraftingVocab.COLUMN_COST_WIDTH), false))
	row.add_child(_column_cell(action, _col_w(HudCraftingVocab.COLUMN_ACTION_WIDTH), false))
	return row

## **ONE KIT'S REBUILD COST** — each item at the recipe the sim suggests for it, the per-pass inputs
## summed by material. An item with no recipe row contributes nothing.
func _kit_rebuild_pairs(need: Dictionary, rows: Dictionary) -> Array:
	var combined: Array = []
	for item_variant in need.get(HudCraftingVocab.KIT_NEED_ITEMS_KEY, []):
		var item: Dictionary = item_variant
		var recipes: Array = item.get(HudCraftingVocab.KIT_ITEM_RECIPES_KEY, [])
		if recipes.is_empty():
			continue
		var row: Dictionary = rows.get(String(item.get(HudCraftingVocab.KIT_ITEM_ID_KEY, "")), {})
		var suggested := String((row.get("offer", {}) as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
		var recipe: Dictionary = recipes[0]
		for candidate in recipes:
			if String((candidate as Dictionary).get(HudCraftingVocab.KIT_RECIPE_ID_KEY, "")) == suggested:
				recipe = candidate
				break
		combined.append_array(recipe.get(HudCraftingVocab.KIT_RECIPE_INPUTS_KEY, []))
	return _kit_input_pairs(combined)

## `4 hide · 2 fibre` — the cost cell's own clauses over `[[material, amount], …]`.
##
## **`wrap` is whether the clauses may break across lines**: the ledger's cost cell is a narrow column and
## wraps like every cost cell, while the picker's radio keeps one recipe's cost on one line so the line
## reads as a unit beside its radio.
func _cost_flow(pairs: Array, font_size: int, wrap: bool = true) -> Container:
	var flow: Container = HFlowContainer.new() if wrap else HBoxContainer.new()
	for i in range(pairs.size()):
		var clause := Label.new()
		clause.text = HudCraftingVocab.COST_CLAUSE_FORMAT % [
			_amount_text(float((pairs[i] as Array)[1])), String((pairs[i] as Array)[0])]
		if i < pairs.size() - 1:
			clause.text += HudCraftingVocab.COST_SEPARATOR
		clause.add_theme_font_size_override("font_size", font_size)
		clause.add_theme_color_override("font_color", HudStyle.INK_DIM)
		flow.add_child(clause)
	return flow

## **THE KIT PICKER**, under its row: `Make how many <Kit>s?` with a `− N +` stepper (default 1, never
## below 1), then per item what the band owns, how many this order makes (N) and the recipe it would use.
func _build_kit_picker(need: Dictionary, rows: Dictionary, free: Dictionary,
		owned_by_item: Dictionary) -> Control:
	var kit_id := String(need.get(HudCraftingVocab.KIT_NEED_KIT_ID_KEY, ""))
	var kits := _kit_count
	var plan := _kit_plan(need, rows, free, kits, owned_by_item)

	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_bottom", HudCraftingVocab.PICKER_MARGIN_BOTTOM)
	host.set_meta(HudCraftingVocab.KIT_PICKER_META, kit_id)
	var box := PanelContainer.new()
	var style := HudStyle.readout_stylebox()
	style.border_color = HudStyle.SIGNAL_DEEP
	style.set_border_width_all(HudCraftingVocab.PICKER_BORDER_WIDTH)
	style.content_margin_left = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_right = HudCraftingVocab.PICKER_PADDING_H
	style.content_margin_top = HudCraftingVocab.PICKER_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.PICKER_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	host.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCraftingVocab.PICKER_LINE_SEPARATION)
	box.add_child(column)

	# --- the question and its stepper
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	head.add_child(_popup_text(HudCraftingVocab.KIT_PICKER_HEADING_FORMAT % _kit_name(need, kit_id),
		HudStyle.INK, HudCraftingVocab.PICKER_HEADING_FONT_SIZE))
	var minus := _crew_button(HudCraftingVocab.KIT_PICKER_COUNT_DECREMENT)
	minus.disabled = kits <= HudCraftingVocab.KIT_COUNT_MIN
	minus.set_meta(HudCraftingVocab.KIT_PICKER_MINUS_META, kit_id)
	minus.pressed.connect(func() -> void: _step_kit_count(-1))
	head.add_child(minus)
	var face := _popup_text(str(kits), HudStyle.INK, HudCraftingVocab.CREW_COUNT_FONT_SIZE)
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.set_meta(HudCraftingVocab.KIT_PICKER_FACE_META, kits)
	head.add_child(face)
	var plus := _crew_button(HudCraftingVocab.KIT_PICKER_COUNT_INCREMENT)
	plus.set_meta(HudCraftingVocab.KIT_PICKER_PLUS_META, kit_id)
	plus.pressed.connect(func() -> void: _step_kit_count(1))
	head.add_child(plus)
	column.add_child(head)

	# --- the table: ITEM · OWNED · MAKE · RECIPE
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", HudCraftingVocab.KIT_PICKER_GRID_H_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudCraftingVocab.KIT_PICKER_GRID_V_SEPARATION)
	var column_heads := [HudCraftingVocab.KIT_PICKER_COLUMN_ITEM, HudCraftingVocab.KIT_PICKER_COLUMN_OWNED,
		HudCraftingVocab.KIT_PICKER_COLUMN_MAKE, HudCraftingVocab.KIT_PICKER_COLUMN_RECIPE]
	var column_widths := [HudCraftingVocab.KIT_PICKER_ITEM_WIDTH, HudCraftingVocab.KIT_PICKER_OWNED_WIDTH,
		HudCraftingVocab.KIT_PICKER_MAKE_WIDTH, 0.0]
	for i in range(column_heads.size()):
		var column_head := _popup_text(String(column_heads[i]).to_upper(), HudStyle.INK_FAINT,
			HudCraftingVocab.COLUMN_HEAD_FONT_SIZE)
		column_head.custom_minimum_size = Vector2(float(column_widths[i]), 0.0)
		grid.add_child(column_head)
	for item_variant in plan["items"]:
		var entry: Dictionary = item_variant
		var item_id := String(entry["item_id"])
		var item_label := _popup_text(String(entry["name"]), HudStyle.INK, HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE)
		item_label.custom_minimum_size = Vector2(HudCraftingVocab.KIT_PICKER_ITEM_WIDTH, 0.0)
		grid.add_child(item_label)
		var owned_label := _popup_text(HudCraftingVocab.OWNED_COUNT_FORMAT % int(entry["owned"]),
			HudStyle.INK_DIM, HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE)
		owned_label.set_meta(HudCraftingVocab.KIT_PICKER_OWNED_META, item_id)
		grid.add_child(owned_label)
		var make_label := _popup_text(str(kits), HudStyle.INK, HudCraftingVocab.KIT_PICKER_CELL_FONT_SIZE)
		make_label.set_meta(HudCraftingVocab.KIT_PICKER_MAKE_META, item_id)
		grid.add_child(make_label)
		grid.add_child(_build_kit_recipe_cell(entry))
	column.add_child(grid)

	# --- the footer: what Start would do, and the two buttons
	column.add_child(_rule(HudStyle.LINE_SOFT))
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	var message := _popup_text("", HudStyle.INK_DIM, HudCraftingVocab.PICKER_NOTE_FONT_SIZE)
	message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var short: Array = plan["short"]
	if not short.is_empty():
		var parts: Array[String] = []
		for pair in short:
			parts.append(HudCraftingVocab.KIT_PICKER_SHORT_PART_FORMAT % [
				String.num(float((pair as Array)[1]), HudCraftingVocab.SHORTFALL_DECIMALS), String((pair as Array)[0])])
		message.add_theme_color_override("font_color", HudStyle.DANGER)
		message.text = HudCraftingVocab.KIT_PICKER_SHORT_FORMAT % [
			HudCraftingVocab.KIT_PICKER_SHORT_SEPARATOR.join(parts), kits]
	else:
		var queued_items := int(plan["queued_items"])
		message.text = (HudCraftingVocab.KIT_PICKER_QUEUES_ONE_FORMAT if queued_items == 1
			else HudCraftingVocab.KIT_PICKER_QUEUES_FORMAT) % queued_items
	message.set_meta(HudCraftingVocab.KIT_PICKER_MESSAGE_META, kit_id)
	footer.add_child(message)
	var cancel := Button.new()
	cancel.text = HudCraftingVocab.PICKER_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	cancel.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(cancel, "ghost")
	cancel.set_meta(HudCraftingVocab.KIT_PICKER_CANCEL_META, kit_id)
	cancel.pressed.connect(func() -> void: _cancel_kit_picker())
	footer.add_child(cancel)
	var start := Button.new()
	start.text = HudCraftingVocab.PICKER_START
	start.focus_mode = Control.FOCUS_NONE
	start.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(start, "primary")
	# The ONLY disable: an item with no queueable recipe, which the sim refuses outright. A shortage never.
	start.disabled = not bool(plan["startable"])
	start.set_meta(HudCraftingVocab.KIT_PICKER_START_META, kit_id)
	var recipe_ids: Array = plan["recipe_ids"]
	start.pressed.connect(func() -> void: _start_kit_order(kit_id, kits, recipe_ids))
	footer.add_child(start)
	column.add_child(footer)
	return host

## **THE RECIPE CELL OF ONE ITEM'S ROW**: nothing when the item adds nothing to the order; the sim's own
## refusal, in its severity's ink, when nothing can be queued; the bare cost of the one recipe there is;
## otherwise one radio per queueable recipe with its cost beside it.
func _build_kit_recipe_cell(entry: Dictionary) -> Control:
	var item_id := String(entry["item_id"])
	var cell := HFlowContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_constant_override("h_separation", HudCraftingVocab.KIT_PICKER_RADIO_SEPARATION)
	cell.set_meta(HudCraftingVocab.KIT_PICKER_RECIPE_CELL_META, item_id)
	var choices: Array = entry["choices"]
	if choices.is_empty():
		var reason := String(entry["reason"])
		if reason != "":
			var why := _popup_text(reason, HudCraftingVocab.REASON_COLORS.get(String(entry["severity"]),
				HudCraftingVocab.REASON_COLOR_QUIET), HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE)
			cell.add_child(why)
		return cell
	if choices.size() == 1:
		cell.add_child(_cost_flow((choices[0] as Dictionary)["inputs"],
			HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE, false))
		return cell
	var group := ButtonGroup.new()
	for choice_variant in choices:
		var choice: Dictionary = choice_variant
		var recipe_id := String(choice["recipe_id"])
		var option := HBoxContainer.new()
		option.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
		var radio := CheckBox.new()
		radio.text = String(choice["label"])
		radio.button_group = group
		radio.focus_mode = Control.FOCUS_NONE
		radio.add_theme_font_size_override("font_size", HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE)
		HudStyle.apply_radio(radio)
		# Set BEFORE the handler is connected, so restating the choice on a rebuild is not a pick.
		radio.button_pressed = recipe_id == String(entry["chosen"])
		radio.set_meta(HudCraftingVocab.KIT_PICKER_RADIO_META, recipe_id)
		radio.toggled.connect(func(on: bool) -> void:
			if on and recipe_id != String(entry["chosen"]):
				_pick_kit_recipe(item_id, recipe_id))
		option.add_child(radio)
		option.add_child(_cost_flow(choice["inputs"], HudCraftingVocab.KIT_PICKER_COST_FONT_SIZE, false))
		cell.add_child(option)
	return cell

## Whether any order on the bench is a part of a kit order.
func _has_kit_part(orders: Array) -> bool:
	for order_variant in orders:
		if order_variant is Dictionary and int((order_variant as Dictionary).get(
				HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER)) != HudCraftingVocab.NO_KIT_ORDER:
			return true
	return false

func _kit_order_in(bench: Dictionary, kit_order: int) -> Dictionary:
	for record_variant in bench.get(HudCraftingVocab.BENCH_KIT_ORDERS_KEY, []):
		if record_variant is Dictionary and int((record_variant as Dictionary).get(
				HudCraftingVocab.KIT_ORDER_ID_KEY, HudCraftingVocab.NO_KIT_ORDER)) == kit_order:
			return record_variant
	return {}

## The kit order the order at `index` belongs to, or `NO_KIT_ORDER`.
func _kit_order_of(orders: Array, index: int) -> int:
	if index < 0 or index >= orders.size() or not (orders[index] is Dictionary):
		return HudCraftingVocab.NO_KIT_ORDER
	return int((orders[index] as Dictionary).get(HudCraftingVocab.ORDER_KIT_ORDER_KEY, HudCraftingVocab.NO_KIT_ORDER))

## The name a kit order goes by: its kit's `display_name`, else the kit id the sim recorded.
func _kit_order_name(record: Dictionary, band: Dictionary) -> String:
	var kit_id := String(record.get(HudCraftingVocab.KIT_ORDER_KIT_ID_KEY, ""))
	return _kit_name(_kit_need_in(band, kit_id), kit_id)

## **A PART'S STATUS WORD** — WORKING when the sim has staffed it, WAITING when a shortage (`danger`)
## stops it, else QUEUED. `[text, ink, tooltip]`.
func _kit_part_status(order: Dictionary) -> Array:
	if _order_crew(order) > 0:
		return [HudCraftingVocab.ORDER_STATUS_WORKING, HudStyle.HEALTHY, ""]
	if String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) == HudCraftingVocab.SEVERITY_DANGER:
		return [HudCraftingVocab.ORDER_STATUS_WAITING, HudStyle.DANGER, ""]
	return [HudCraftingVocab.ORDER_STATUS_QUEUED, HudStyle.INK_DIM, ""]

## An invisible, dead stand-in for a control a row does not carry, so the columns line up down the queue
## (the head row's ↑ idiom).
func _hidden_queue_button(glyph: String) -> Button:
	var button := _queue_button(glyph, "")
	button.disabled = true
	button.modulate = Color(1.0, 1.0, 1.0, 0.0)
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return button

func _kit_slot(width: float) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(width, 0.0)
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return slot

## **ONE KIT ORDER, ONE BOX** — a status word, `Kit · N noun`, a progress bar and `m of t made`, the parts
## summed on a sub-line while folded, and the whole kit's ↑ and ✕. Unfolded, each part is a row of its own
## with a `− made/count +` and nothing else: a part is raised and removed by the kit, not by itself.
func _build_kit_order_box(kit_order: int, orders: Array, bench: Dictionary, payload: Dictionary) -> Control:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var record := _kit_order_in(bench, kit_order)
	var made := int(record.get(HudCraftingVocab.KIT_ORDER_DONE_KEY, 0))
	var pending := 0
	var working := false
	var all_waiting := true
	var part_indices: Array[int] = []
	var summary: Array[String] = []
	for index in range(orders.size()):
		if _kit_order_of(orders, index) != kit_order:
			continue
		var order: Dictionary = orders[index]
		var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
		var part_made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
		part_indices.append(index)
		made += part_made
		pending += maxi(count - part_made, 0)
		var waiting := String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, "")) == HudCraftingVocab.SEVERITY_DANGER
		if _order_crew(order) > 0:
			working = true
		if not waiting:
			all_waiting = false
		var recipe := _recipe_of(String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, "")), payload)
		var item_name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
		if item_name == "":
			item_name = String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))
		summary.append(HudCraftingVocab.KIT_ORDER_PART_FORMAT % [item_name, part_made, count])
	var total := made + pending

	var status_text := HudCraftingVocab.ORDER_STATUS_QUEUED
	var status_ink := HudStyle.INK_DIM
	if working:
		status_text = HudCraftingVocab.ORDER_STATUS_WORKING
		status_ink = HudStyle.HEALTHY
	elif all_waiting and not part_indices.is_empty():
		status_text = HudCraftingVocab.ORDER_STATUS_WAITING
		status_ink = HudStyle.DANGER

	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_top", HudCraftingVocab.KIT_ORDER_BOX_MARGIN_V)
	host.add_theme_constant_override("margin_bottom", HudCraftingVocab.KIT_ORDER_BOX_MARGIN_V)
	host.set_meta(HudCraftingVocab.KIT_ORDER_BOX_META, kit_order)
	var box := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = HudStyle.PANEL_SOLID
	style.border_color = HudStyle.LINE_SOFT
	style.set_border_width_all(HudCraftingVocab.KIT_ORDER_BOX_BORDER_WIDTH)
	style.set_corner_radius_all(HudCraftingVocab.KIT_ORDER_BOX_CORNER_RADIUS)
	style.content_margin_left = HudCraftingVocab.KIT_ORDER_BOX_PADDING_H
	style.content_margin_right = HudCraftingVocab.KIT_ORDER_BOX_PADDING_H
	style.content_margin_top = HudCraftingVocab.KIT_ORDER_BOX_PADDING_V
	style.content_margin_bottom = HudCraftingVocab.KIT_ORDER_BOX_PADDING_V
	box.add_theme_stylebox_override("panel", style)
	host.add_child(box)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 0)
	box.add_child(inner)

	var unfolded := bool(_kit_unfolded.get(kit_order, false))
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", HudCraftingVocab.QUEUE_ROW_SEPARATION)
	var status := Label.new()
	status.text = status_text.to_upper()
	status.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_STATUS_WIDTH, 0.0)
	status.add_theme_font_size_override("font_size", HudCraftingVocab.ORDER_STATUS_FONT_SIZE)
	status.add_theme_color_override("font_color", status_ink)
	status.set_meta(HudCraftingVocab.KIT_ORDER_STATUS_META, kit_order)
	header.add_child(status)

	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 0)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var fold := Button.new()
	fold.text = HudCraftingVocab.GROUP_HEAD_CARET_OPEN if unfolded else HudCraftingVocab.GROUP_HEAD_CARET_FOLDED
	fold.flat = true
	fold.focus_mode = Control.FOCUS_NONE
	fold.tooltip_text = HudCraftingVocab.KIT_ORDER_FOLD_TOOLTIP
	fold.add_theme_stylebox_override("normal", HudStyle.empty_stylebox())
	fold.add_theme_stylebox_override("hover", HudStyle.empty_stylebox())
	fold.add_theme_stylebox_override("pressed", HudStyle.empty_stylebox())
	fold.add_theme_stylebox_override("focus", HudStyle.empty_stylebox())
	fold.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	fold.add_theme_color_override("font_color", HudStyle.INK_DIM)
	fold.add_theme_color_override("font_hover_color", HudStyle.INK)
	fold.set_meta(HudCraftingVocab.KIT_ORDER_FOLD_META, kit_order)
	fold.pressed.connect(func() -> void: _toggle_kit_order_fold(kit_order))
	line.add_child(fold)
	var title := Label.new()
	title.text = HudCraftingVocab.KIT_ORDER_TITLE_FORMAT % [_kit_order_name(record, band),
		int(record.get(HudCraftingVocab.KIT_ORDER_KITS_KEY, 0))]
	title.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	title.set_meta(HudCraftingVocab.KIT_ORDER_TITLE_META, kit_order)
	line.add_child(title)
	var bar := _bar(float(made) / float(total) if total > 0 else 0.0, HudStyle.HEALTHY,
		HudCraftingVocab.KIT_ORDER_BAR_HEIGHT)
	bar.custom_minimum_size = Vector2(HudCraftingVocab.KIT_ORDER_BAR_WIDTH, HudCraftingVocab.KIT_ORDER_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(bar)
	var progress := Label.new()
	progress.text = HudCraftingVocab.KIT_ORDER_PROGRESS_FORMAT % [made, total]
	progress.add_theme_font_size_override("font_size", HudCraftingVocab.ORDER_REASON_FONT_SIZE)
	progress.add_theme_color_override("font_color", HudStyle.INK_DIM)
	progress.set_meta(HudCraftingVocab.KIT_ORDER_PROGRESS_META, kit_order)
	line.add_child(progress)
	words.add_child(line)
	if not unfolded:
		var sub := _forecast_label(HudCraftingVocab.KIT_ORDER_PART_SEPARATOR.join(summary),
			HudCraftingVocab.ORDER_REASON_FONT_SIZE)
		sub.set_meta(HudCraftingVocab.KIT_ORDER_SUMMARY_META, kit_order)
		words.add_child(sub)
	header.add_child(words)

	# The count stepper's three columns stay empty so the ↑ and ✕ line up with every other row's.
	header.add_child(_kit_slot(HudCraftingVocab.QUEUE_BUTTON_SIZE))
	header.add_child(_kit_slot(HudCraftingVocab.ORDER_COUNT_WIDTH))
	header.add_child(_kit_slot(HudCraftingVocab.QUEUE_BUTTON_SIZE))
	var first_index: int = part_indices[0] if not part_indices.is_empty() else 0
	if first_index == HudCraftingVocab.ORDER_HEAD_INDEX:
		# At the head the kit has nowhere to go up to (the server refuses it): a dead, invisible stand-in.
		header.add_child(_hidden_queue_button(HudCraftingVocab.ORDER_RAISE_GLYPH))
	else:
		var raise := _queue_button(HudCraftingVocab.ORDER_RAISE_GLYPH, HudCraftingVocab.KIT_ORDER_RAISE_TOOLTIP)
		raise.set_meta(HudCraftingVocab.KIT_ORDER_RAISE_META, kit_order)
		raise.pressed.connect(func() -> void: kit_raise_requested.emit(kit_order))
		header.add_child(raise)
	var remove := _queue_button(HudCraftingVocab.ORDER_REMOVE_GLYPH, HudCraftingVocab.KIT_ORDER_REMOVE_TOOLTIP)
	remove.set_meta(HudCraftingVocab.KIT_ORDER_REMOVE_META, kit_order)
	remove.pressed.connect(func() -> void: kit_remove_requested.emit(kit_order))
	header.add_child(remove)
	inner.add_child(header)

	if unfolded:
		for index in part_indices:
			inner.add_child(_rule(HudStyle.LINE_SOFT))
			inner.add_child(_build_kit_part_row(index, orders[index], payload))
	return host

func _toggle_kit_order_fold(kit_order: int) -> void:
	_kit_unfolded[kit_order] = not bool(_kit_unfolded.get(kit_order, false))
	if not _payload.is_empty():
		render(_payload)

## **ONE PART OF A KIT ORDER** — its name and status word, its reason or forecast beneath, and a
## `− made/count +` that addresses the part by its own order index. No ↑ and no ✕: the kit moves and goes
## as one.
func _build_kit_part_row(index: int, order: Dictionary, payload: Dictionary) -> Control:
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCraftingVocab.QUEUE_ROW_SEPARATION)
	row.set_meta(HudCraftingVocab.KIT_ORDER_PART_META, index)
	row.add_child(_kit_slot(HudCraftingVocab.KIT_ORDER_PART_INDENT))

	var words := VBoxContainer.new()
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 0)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", HudCraftingVocab.KIT_ORDER_PART_STATUS_MARGIN)
	var name_label := Label.new()
	name_label.text = _order_name(order, payload)
	name_label.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	name_row.add_child(name_label)
	var state := _kit_part_status(order)
	var status := Label.new()
	status.text = String(state[0]).to_upper()
	status.add_theme_font_size_override("font_size", HudCraftingVocab.ORDER_STATUS_FONT_SIZE)
	status.add_theme_color_override("font_color", state[1])
	status.set_meta(HudCraftingVocab.KIT_ORDER_PART_STATUS_META, index)
	if String(state[2]) != "":
		HudWidgets.set_label_tooltip(status, String(state[2]))
	name_row.add_child(status)
	words.add_child(name_row)
	var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, ""))
	if blocked != "":
		var reason := Label.new()
		reason.text = blocked
		reason.add_theme_font_size_override("font_size", HudCraftingVocab.ORDER_REASON_FONT_SIZE)
		reason.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		reason.set_meta(HudCraftingVocab.ORDER_REASON_META, index)
		words.add_child(reason)
	else:
		var forecast := _shortfall_text(order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, []))
		if forecast != "":
			var forecast_label := _forecast_label(forecast, HudCraftingVocab.ORDER_REASON_FONT_SIZE)
			forecast_label.set_meta(HudCraftingVocab.ORDER_SHORT_TO_FINISH_META, index)
			words.add_child(forecast_label)
	row.add_child(words)

	var minus := _queue_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "")
	_wire_count_decrement(minus, index, count, made)
	row.add_child(minus)
	var face := Label.new()
	face.text = HudCraftingVocab.ORDER_MADE_OF_COUNT_FORMAT % [made, count]
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	face.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	face.add_theme_color_override("font_color", HudStyle.INK)
	HudWidgets.set_label_tooltip(face, HudCraftingVocab.ORDER_COUNT_TOOLTIP)
	row.add_child(face)
	var plus := _queue_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "")
	_wire_count_increment(plus, index, count)
	row.add_child(plus)
	row.add_child(_hidden_queue_button(HudCraftingVocab.ORDER_RAISE_GLYPH))
	row.add_child(_hidden_queue_button(HudCraftingVocab.ORDER_REMOVE_GLYPH))
	return row

# ---- suggestions: what to make next, ranked by who is going without ---------

## **THE SIM'S LIST, IN THE SIM'S ORDER** (`docs/plan_crafting_and_materials.md` §7 → "Suggestions"),
## at the top of the main column: it is the panel's opening answer to *what should I make*. Ranked
## sim-side by the workers going without the item — this panel neither re-sorts nor re-scores — and
## NOT capped: every suggestion gets a row, inside the card's own internal scroll.
##
## **AN EMPTY LIST DRAWS NOTHING**, not even its head: nobody going without is the ordinary state, and
## a line saying so would be a row spent on every frame to report good news.
func _build_suggestions(payload: Dictionary) -> void:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var suggestions: Array = band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, [])
	if suggestions.is_empty():
		return
	var section := VBoxContainer.new()
	section.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	section.add_child(_zone_head(HudCraftingVocab.SUGGESTIONS_HEAD))
	var table := VBoxContainer.new()
	table.add_theme_constant_override("separation", 0)
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.add_child(_rule(HudStyle.LINE))
	# The sim ranks coming-up-only entries after every shortage, so one pass keeps its order; the
	# "Coming up" subhead is dropped in before the first of them.
	var coming_up_head_drawn := false
	for suggestion_variant in suggestions:
		if not (suggestion_variant is Dictionary):
			continue
		var suggestion: Dictionary = suggestion_variant
		var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
		if _is_coming_up_only(suggestion) and not coming_up_head_drawn:
			coming_up_head_drawn = true
			var sub_head := _zone_head(HudCraftingVocab.SUGGESTIONS_COMING_UP_HEAD)
			sub_head.add_theme_color_override("font_color", HudStyle.INK_DIM)
			table.add_child(sub_head)
			table.add_child(_rule(HudStyle.LINE))
		table.add_child(_build_suggestion_row(suggestion, payload))
		# The recipe picker, when this suggestion's Queue opened it — under the suggestion, where the
		# choice was asked, never under the ledger row of the same item.
		if _picker_in_suggestions and item_id == _picker_row:
			var row := _row_in(payload, item_id)
			if not row.is_empty():
				table.add_child(_build_make_picker(row, payload))
		table.add_child(_rule(HudStyle.LINE_SOFT))
	section.add_child(table)
	_main.add_child(section)

## **ONE SUGGESTION, TWO LINES**: the item and its count, then the ONE consequence the shortage costs
## (`_suggestion_consequence`). Its sources — which consumers are short — ride the row's hover, one line
## each, because a list of them would take the row past the panel's two-line copy.
##
## **WHETHER IT CAN BE MADE IS THE OFFER'S QUESTION**, so the row joins the item's ledger row: Queue is
## live when any of its recipes can be made, sends the suggestion's WHOLE count, and on an item with
## several recipes opens the same picker Make opens. A refused item keeps its row with the offer's own
## refusal words under a dead button, in the faint ink — the suggestion still says who is going without,
## and the refusal says why queueing it would not help yet.
func _build_suggestion_row(suggestion: Dictionary, payload: Dictionary) -> Control:
	var item_id := String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, ""))
	var count := int(suggestion.get(HudCraftingVocab.SUGGESTION_COUNT_KEY, 0))
	var coming_up_only := _is_coming_up_only(suggestion)
	var ledger_row := _row_in(payload, item_id)
	var row := _ledger_row_container()
	row.set_meta(HudCraftingVocab.SUGGESTION_META, item_id)
	row.tooltip_text = _coming_up_tooltip(suggestion) if coming_up_only \
		else _suggestion_tooltip(suggestion, _is_material_row(ledger_row))
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	if coming_up_only:
		row.set_meta(HudCraftingVocab.SUGGESTION_COMING_UP_META, item_id)

	var skipped: bool = _auto_skipped_items(payload).has(item_id)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	var title := Label.new()
	title.text = HudCraftingVocab.SUGGESTION_TITLE_FORMAT % [_suggestion_item_name(item_id, ledger_row), count]
	title.add_theme_font_size_override("font_size", HudCraftingVocab.SUGGESTION_NAME_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	var tribe_mark := HudCraftingVocab.for_tribe_mark(
		int(suggestion.get(HudCraftingVocab.SUGGESTION_FOR_TRIBE_COUNT_KEY, 0)), count, _payload_is_ward(payload))
	if tribe_mark == "":
		words.add_child(title)
	else:
		var title_line := HBoxContainer.new()
		title_line.add_theme_constant_override("separation", HudCraftingVocab.FOR_TRIBE_MARK_SEPARATION)
		title_line.add_child(title)
		title_line.add_child(_for_tribe_label(tribe_mark))
		words.add_child(title_line)
	var consequence := Label.new()
	consequence.add_theme_font_size_override("font_size", HudCraftingVocab.SUGGESTION_LINE_FONT_SIZE)
	if coming_up_only:
		# NEUTRAL: nobody is without it yet, so no amber - only when the stock runs out.
		consequence.text = _wear_out_text(suggestion)
		consequence.add_theme_color_override("font_color", HudStyle.INK_DIM)
	else:
		consequence.text = _suggestion_consequence(suggestion, payload)
		var upcoming := int(suggestion.get(HudCraftingVocab.SUGGESTION_UPCOMING_COUNT_KEY, 0))
		if upcoming > 0:
			consequence.text += HudCraftingVocab.SUGGESTION_WEARING_OUT_NOTE_FORMAT % upcoming
		# AMBER: people are working short right now — a warning beside the number it explains. A bench
		# tool is an opportunity and nobody is short, so its reason is quiet.
		var bench_tool := not _bench_source(suggestion).is_empty()
		consequence.add_theme_color_override("font_color", HudStyle.INK_DIM if bench_tool else HudStyle.WARN)
	words.add_child(consequence)
	var short_text := _shortfall_text(suggestion.get(HudCraftingVocab.SUGGESTION_SHORTFALLS_KEY, []),
		HudCraftingVocab.SUGGESTION_SHORTFALL_TAIL_FORMAT, count)
	if skipped:
		# Dim the name and consequence; the red shortfall gives way to the faint skipped note. Queue
		# stays live - the player can always queue it by hand.
		title.modulate.a = HudCraftingVocab.AUTO_SKIPPED_DIM_ALPHA
		consequence.modulate.a = HudCraftingVocab.AUTO_SKIPPED_DIM_ALPHA
		var note := _forecast_label(_auto_skipped_note(ledger_row), HudCraftingVocab.SUGGESTION_LINE_FONT_SIZE)
		note.set_meta(HudCraftingVocab.AUTO_SKIPPED_NOTE_META, item_id)
		words.add_child(note)
	elif short_text != "":
		var short_line := _forecast_label(short_text, HudCraftingVocab.SUGGESTION_LINE_FONT_SIZE)
		short_line.set_meta(HudCraftingVocab.SUGGESTION_SHORTFALL_META, item_id)
		words.add_child(short_line)
	row.add_child(_column_cell(words, 0.0, true))

	var action := VBoxContainer.new()
	action.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	var button := Button.new()
	button.text = HudCraftingVocab.SUGGESTION_QUEUE_LABEL
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", HudCraftingVocab.ACTION_FONT_SIZE)
	HudStyle.apply_button(button, "primary")
	button.set_meta(HudCraftingVocab.SUGGESTION_QUEUE_META, item_id)
	button.disabled = ledger_row.is_empty() or count < 1 or not _row_queueable(ledger_row)
	if not button.disabled:
		var offers: Array = ledger_row["offers"]
		if offers.size() == 1:
			var recipe_id := String((offers[0] as Dictionary).get(HudCraftingVocab.OFFER_RECIPE_ID_KEY, ""))
			button.pressed.connect(func() -> void: enqueue_requested.emit(recipe_id, count))
		else:
			button.pressed.connect(func() -> void: _toggle_suggestion_picker(item_id, count))
	action.add_child(button)
	if button.disabled and not ledger_row.is_empty():
		var reason := String((ledger_row["offer"] as Dictionary).get(HudCraftingVocab.OFFER_REASON_KEY, ""))
		if reason != "":
			var why := Label.new()
			why.text = reason
			why.add_theme_font_size_override("font_size", HudCraftingVocab.REASON_FONT_SIZE)
			why.add_theme_color_override("font_color", HudStyle.INK_FAINT)
			why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			why.custom_minimum_size = Vector2(HudCraftingVocab.SUGGESTION_ACTION_WIDTH, 0.0)
			why.set_meta(HudCraftingVocab.SUGGESTION_REASON_META, item_id)
			action.add_child(why)
	row.add_child(_column_cell(action, HudCraftingVocab.SUGGESTION_ACTION_WIDTH, false))
	return row

## The muted "— for the tribe" tail on an item's own line.
## Is the band on this payload a ward of a city? Its tribe wording is the city's then (`HudTribeVocab.CITY_*`).
func _payload_is_ward(payload: Dictionary) -> bool:
	return TribeRoster.is_ward(payload.get(PAYLOAD_BAND, {}))

func _for_tribe_label(mark: String) -> Label:
	var label := Label.new()
	label.text = mark
	label.add_theme_font_size_override("font_size", HudCraftingVocab.FOR_TRIBE_MARK_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	label.set_meta(HudCraftingVocab.FOR_TRIBE_META, true)
	return label

## A coming-up-only entry: the wear forecast alone put it here - no consumer is short today.
func _is_coming_up_only(suggestion: Dictionary) -> bool:
	var sources: Array = suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, [])
	return sources.is_empty() \
		and int(suggestion.get(HudCraftingVocab.SUGGESTION_UPCOMING_COUNT_KEY, 0)) > 0

## `wear out in ~4 turns`: the published turns rounded UP, `~1 turn` at one.
func _wear_out_text(suggestion: Dictionary) -> String:
	var turns := maxi(1, ceili(float(suggestion.get(HudCraftingVocab.SUGGESTION_EXPIRES_IN_TURNS_KEY, 0.0))))
	if turns == 1:
		return HudCraftingVocab.SUGGESTION_WEAR_OUT_ONE
	return HudCraftingVocab.SUGGESTION_WEAR_OUT_FORMAT % turns

func _coming_up_tooltip(suggestion: Dictionary) -> String:
	var lead := int(suggestion.get(HudCraftingVocab.SUGGESTION_LEAD_TURNS_KEY, 0))
	if lead < 1:
		return ""
	if lead == 1:
		return HudCraftingVocab.SUGGESTION_COMING_UP_TOOLTIP_ONE
	return HudCraftingVocab.SUGGESTION_COMING_UP_TOOLTIP_FORMAT % lead

## The item's name — the sim's `displayName` on the item's offers, which the ledger row already
## carries. An item this band has no offer for (the catalogues not yet ingested) names itself by id
## rather than going blank.
func _suggestion_item_name(item_id: String, ledger_row: Dictionary) -> String:
	if not ledger_row.is_empty():
		var name := String((ledger_row["offer"] as Dictionary).get(HudCraftingVocab.OFFER_DISPLAY_NAME_KEY, ""))
		if name != "":
			return name
	return HudCraftingVocab.SUGGESTION_ITEM_FALLBACK_FORMAT % item_id

func _suggestion_consequence(suggestion: Dictionary, payload: Dictionary = {}) -> String:
	var bench := _bench_source(suggestion)
	if not bench.is_empty():
		return _bench_reason(suggestion, bench)
	var ledger_row := _row_in(payload, String(suggestion.get(HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, "")))
	if _is_material_row(ledger_row):
		return _material_suggestion_consequence(suggestion, payload, ledger_row)
	var queued := _first_build_source(suggestion)
	if not queued.is_empty():
		var builders := float(queued.get(HudCraftingVocab.SOURCE_WORKERS_WITHOUT_KEY, 0.0))
		if is_equal_approx(builders, 1.0):
			return HudCraftingVocab.SUGGESTION_BUILD_ONE_FORMAT % _build_label(queued)
		return HudCraftingVocab.SUGGESTION_BUILD_FORMAT % [
			_amount_text(builders), _build_label(queued)]
	var work := float(suggestion.get(HudCraftingVocab.SUGGESTION_WORK_PER_TURN_KEY, 0.0))
	if work > 0.0:
		return HudCraftingVocab.SUGGESTION_WORK_FORMAT % _amount_text(work)
	return HudCraftingVocab.SUGGESTION_WITHOUT_FORMAT % [
		_amount_text(float(suggestion.get(HudCraftingVocab.SUGGESTION_WORKERS_WITHOUT_KEY, 0.0))),
		_suggestion_crew_noun(suggestion)]

## Is this ledger row a material the bench makes (a `stock` recipe), not a piece of equipment?
func _is_material_row(row: Dictionary) -> bool:
	return not row.is_empty() and String(row.get("group", "")) == HudCraftingVocab.GROUP_STOCK

func _material_suggestion_consequence(suggestion: Dictionary, payload: Dictionary,
		ledger_row: Dictionary) -> String:
	var missing := 0.0
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if source_variant is Dictionary:
			missing += float((source_variant as Dictionary).get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0))
	var queued := _first_build_source(suggestion)
	var subject := HudCraftingVocab.SUGGESTION_MATERIAL_TOP_JOB if queued.is_empty() \
		else _build_label(queued)
	return HudCraftingVocab.SUGGESTION_MATERIAL_FORMAT % [_amount_text(missing),
		_suggestion_item_name("", ledger_row), subject]

## **THE FIRST DECLARED-BUILD SOURCE, WHEN NOTHING ELSE IS SHORT** - `{}` unless the suggestion carries a
## `build` line (a declared build whose builders are short of the item) and every line is a build line. Any
## take, site or pool source is the more urgent fact, so a mixed suggestion keeps the ordinary wording.
func _first_build_source(suggestion: Dictionary) -> Dictionary:
	var best := {}
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if not (source_variant is Dictionary):
			continue
		var source: Dictionary = source_variant
		if String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, "")) != HudCraftingVocab.SOURCE_KIND_BUILD:
			return {}
		if best.is_empty():
			best = source
	return best

## The bench source of a bench-tool suggestion, `{}` for any other. A bench source is no worker going
## without, so it never reaches the `N without` wording.
func _bench_source(suggestion: Dictionary) -> Dictionary:
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if source_variant is Dictionary and String((source_variant as Dictionary).get(
				HudCraftingVocab.SOURCE_KIND_KEY, "")) == HudCraftingVocab.SOURCE_KIND_BENCH:
			return source_variant
	return {}

## `Saves about 36 bench turns on tanning (takes 24 to make)` - whole turns off the two published floats.
## The source's `material` is the bench's CRAFT id, named by the craft track's own `display_name`.
func _bench_reason(suggestion: Dictionary, source: Dictionary) -> String:
	var saved := roundi(float(suggestion.get(HudCraftingVocab.SUGGESTION_BENCH_TURNS_SAVED_KEY, 0.0)))
	var build := roundi(float(suggestion.get(HudCraftingVocab.SUGGESTION_BENCH_BUILD_TURNS_KEY, 0.0)))
	var craft := _craft_display_name(String(source.get(HudCraftingVocab.SOURCE_MATERIAL_KEY, "")), _payload).to_lower()
	if craft == "":
		craft = HudCraftingVocab.SUGGESTION_BENCH_CRAFT_FALLBACK
	var material := craft
	if saved == 1:
		return HudCraftingVocab.SUGGESTION_BENCH_SAVED_ONE_FORMAT % [material, build]
	if build == 1:
		return HudCraftingVocab.SUGGESTION_BENCH_BUILD_ONE_FORMAT % [saved, material]
	return HudCraftingVocab.SUGGESTION_BENCH_FORMAT % [saved, material, build]

## The build's own name - its job and target, with no position: a declared build is named by the site
## it is raised on (`Tame (12, 4)`), not by a place in a line.
func _build_label(source: Dictionary) -> String:
	# A herd build (a pen) carries its `fauna_id` and NO tile - the server leaves it at 0,0 - so it is
	# named by the herd's species, never by a position.
	var fauna := String(source.get(HudCraftingVocab.SOURCE_FAUNA_ID_KEY, ""))
	if fauna != "" and String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, "")) == SourceForecast.LABOR_KIND_HUNT:
		var species := String(herd_label_for_id.call(fauna)) if herd_label_for_id.is_valid() else ""
		if species == "" or species == fauna:
			return HudCraftingVocab.SUGGESTION_BUILD_PEN_UNNAMED
		return HudCraftingVocab.SUGGESTION_BUILD_PEN_FORMAT % species.to_lower()
	return HudWorkVocab.build_site_subject(String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, "")),
		int(source.get(HudCraftingVocab.SOURCE_TARGET_X_KEY, -1)),
		int(source.get(HudCraftingVocab.SOURCE_TARGET_Y_KEY, -1)), "")

## The crew noun for `N … without`: the job's own word where EVERY source shares one job that has one
## (`3 hunters without`), else `workers` — a suggestion drawn from hunters and builders at once is
## about workers, and naming one of the two jobs would undercount the other.
func _suggestion_crew_noun(suggestion: Dictionary) -> String:
	var noun := ""
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if not (source_variant is Dictionary):
			continue
		var this := _job_crew_noun(String((source_variant as Dictionary).get(
			HudCraftingVocab.SOURCE_JOB_KEY, "")))
		if this == "" or (noun != "" and this != noun):
			return HudCraftingVocab.SUGGESTION_WORKER_NOUN
		noun = this
	return noun.to_lower() if noun != "" else HudCraftingVocab.SUGGESTION_WORKER_NOUN

static func _job_crew_noun(job: String) -> String:
	match job:
		SourceForecast.LABOR_KIND_HUNT:
			return HudComposeVocab.HUNT_CREW_LABEL
		SourceForecast.LABOR_KIND_FORAGE:
			return HudComposeVocab.HARVEST_CREW_LABEL
	return ""

## **THE SOURCES, ONE LINE EACH, ON THE ROW'S HOVER** — who is short, where, by how many units, how
## many people that leaves without, and the work a turn where the shortage costs work.
func _suggestion_tooltip(suggestion: Dictionary, is_material: bool = false) -> String:
	var lines: Array[String] = []
	for source_variant in suggestion.get(HudCraftingVocab.SUGGESTION_SOURCES_KEY, []):
		if source_variant is Dictionary and String((source_variant as Dictionary).get(
				HudCraftingVocab.SOURCE_KIND_KEY, "")) == HudCraftingVocab.SOURCE_KIND_BENCH:
			lines.append(_bench_reason(suggestion, source_variant))
		elif source_variant is Dictionary:
			lines.append(_suggestion_source_line(source_variant, is_material))
	return HudCraftingVocab.SUGGESTION_TOOLTIP_SEPARATOR.join(lines)

func _suggestion_source_line(source: Dictionary, is_material: bool = false) -> String:
	var job := String(source.get(HudCraftingVocab.SOURCE_JOB_KEY, ""))
	var who := _job_crew_noun(job)
	if who == "":
		who = _job_source_name(job)
	var fauna := String(source.get(HudCraftingVocab.SOURCE_FAUNA_ID_KEY, ""))
	var kind := String(source.get(HudCraftingVocab.SOURCE_KIND_KEY, ""))
	if fauna != "":
		who = HudCraftingVocab.SUGGESTION_SOURCE_ON_FAUNA_FORMAT % [who, fauna.capitalize()]
	elif kind != HudCraftingVocab.SOURCE_KIND_POOL and _source_names_a_tile(job):
		who = HudCraftingVocab.SUGGESTION_SOURCE_AT_TILE_FORMAT % [who,
			int(source.get(HudCraftingVocab.SOURCE_TARGET_X_KEY, 0)),
			int(source.get(HudCraftingVocab.SOURCE_TARGET_Y_KEY, 0))]
	var material := String(source.get(HudCraftingVocab.SOURCE_MATERIAL_KEY, ""))
	if material != "":
		who = HudCraftingVocab.SUGGESTION_SOURCE_MATERIAL_FORMAT % [who, material]
	if kind == HudCraftingVocab.SOURCE_KIND_SITE:
		who = HudCraftingVocab.SUGGESTION_SOURCE_KEEPING_FORMAT % who
	if is_material:
		return HudCraftingVocab.SUGGESTION_MATERIAL_SOURCE_FORMAT % [who,
			_amount_text(float(source.get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0)))]
	var line := HudCraftingVocab.SUGGESTION_SOURCE_FORMAT % [who,
		_amount_text(float(source.get(HudCraftingVocab.SOURCE_MISSING_UNITS_KEY, 0.0))),
		_amount_text(float(source.get(HudCraftingVocab.SOURCE_WORKERS_WITHOUT_KEY, 0.0)))]
	var work := float(source.get(HudCraftingVocab.SOURCE_WORK_PER_TURN_KEY, 0.0))
	if work > 0.0:
		line += HudCraftingVocab.SUGGESTION_SOURCE_WORK_FORMAT % _amount_text(work)
	return line

## A source's name where no crew noun exists: the role card's own name for the band-wide roles and the
## road pool, else the job token as it arrives, capitalised.
static func _job_source_name(job: String) -> String:
	match job:
		HudConst.LABOR_KIND_ROADWORK:
			return HudWorkVocab.ROLE_NAME_ROADWORK
		HudConst.LABOR_KIND_SCOUT:
			return HudWorkVocab.ROLE_NAME_SCOUT
		HudConst.LABOR_KIND_WARRIOR:
			return HudWorkVocab.ROLE_NAME_WARRIOR
	return job.capitalize()

## Whether a source's target tile is part of its name: a site or take row on a patch or a working is
## worked AT a tile; a band-wide role (`scout`, `warrior`) carries no target.
static func _source_names_a_tile(job: String) -> bool:
	return job != HudConst.LABOR_KIND_SCOUT and job != HudConst.LABOR_KIND_WARRIOR

## The suggestion for `item_id` in the payload's band, `{}` when the sim no longer publishes one.
func _auto_skipped_items(payload: Dictionary) -> Array:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	var bench = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	return bench.get(HudCraftingVocab.BENCH_AUTO_SKIPPED_KEY, []) if bench is Dictionary else []

func _suggestion_in(payload: Dictionary, item_id: String) -> Dictionary:
	var band: Dictionary = payload.get(PAYLOAD_BAND, {})
	for suggestion_variant in band.get(HudCraftingVocab.BAND_CRAFT_SUGGESTIONS_KEY, []):
		if suggestion_variant is Dictionary and String((suggestion_variant as Dictionary).get(
				HudCraftingVocab.SUGGESTION_ITEM_ID_KEY, "")) == item_id:
			return suggestion_variant
	return {}

# ---- the queue: one bench works its orders in turn --------------------------

## **EVERY ORDER IS A ROW, UNCAPPED** (§7 → "The queue", #873). Each keeps its published index, which is
## the `order` the queue verbs address (`bench_order_count`, `bench_remove`, `bench_raise`,
## `bench_priority`). **A kit order's parts are ONE box, drawn where its first part sits** — the box is
## the kit's whole progress.
func _build_queue(orders: Array, bench: Dictionary, payload: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	# A picker left open on an order that has since left the queue closes with it.
	if _priority_order >= orders.size():
		_priority_order = HudCraftingVocab.NO_ORDER
	var boxed := {}
	for index in range(orders.size()):
		if not (orders[index] is Dictionary):
			continue
		var kit_order := _kit_order_of(orders, index)
		if kit_order != HudCraftingVocab.NO_KIT_ORDER:
			if not boxed.has(kit_order):
				boxed[kit_order] = true
				column.add_child(_build_kit_order_box(kit_order, orders, bench, payload))
		else:
			column.add_child(_build_order_row(index, orders[index], bench, payload))
	return column

## The `−` of any order's count, wherever it is drawn: dead at `made + 1`, valued the order index.
func _wire_count_decrement(minus: Button, index: int, count: int, made: int) -> void:
	minus.disabled = count - 1 <= made
	minus.tooltip_text = HudCraftingVocab.ORDER_COUNT_FLOOR_TOOLTIP if minus.disabled \
		else HudCraftingVocab.ORDER_COUNT_TOOLTIP
	minus.set_meta(HudCraftingVocab.ORDER_DECREMENT_META, index)
	minus.pressed.connect(func() -> void: order_count_changed.emit(index, count - 1))

func _wire_count_increment(plus: Button, index: int, count: int) -> void:
	plus.tooltip_text = HudCraftingVocab.ORDER_COUNT_TOOLTIP
	plus.set_meta(HudCraftingVocab.ORDER_INCREMENT_META, index)
	plus.pressed.connect(func() -> void: order_count_changed.emit(index, count + 1))

## **ONE ORDER** — three stacked pieces, the panel's two-line copy limit holding for the words:
##   1. the name line: what it makes (+ the AUTO tag), its `Priority: …` link, `made/count` inside its
##      own `− n +`, `↑` (not on index 0) and `✕`;
##   2. the meters: the crew bar (`CrewSplitMarks`, the work strip's own bar) beside the progress bar;
##   3. the sub line (`_order_sub_text`), one muted line.
##
## **THE CREW BAR IS THE SIM'S STAFFING, DRAWN.** At the tool (`crew_at_tool`, the bright green), by hand
## (`crew_by_hand`) and the room left under the cap (`crew_cap` less both, floored at zero) as hollow
## seats; an order whose recipe has no bench tool simply has no at-tool segment. The words on its hover
## are `HudWorkVocab.crew_bar_words`. **The progress bar's figures — work, rate, what it teaches — ride
## its tooltip, not its face.**
func _build_order_row(index: int, order: Dictionary, bench: Dictionary, payload: Dictionary) -> Control:
	var drawn := bool(order.get(HudCraftingVocab.ORDER_DRAWN_KEY, false))
	var count := int(order.get(HudCraftingVocab.ORDER_COUNT_KEY, 0))
	var made := int(order.get(HudCraftingVocab.ORDER_MADE_KEY, 0))
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", HudCraftingVocab.ROW_SEPARATION)
	wrap.set_meta(HudCraftingVocab.QUEUE_ROW_META, index)
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", HudCraftingVocab.ORDER_ROW_PADDING_V)
	pad.add_theme_constant_override("margin_bottom", HudCraftingVocab.ORDER_ROW_PADDING_V)
	pad.add_child(wrap)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCraftingVocab.QUEUE_ROW_SEPARATION)
	var name_row := HBoxContainer.new()
	name_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_row.add_theme_constant_override("separation", HudCraftingVocab.AUTO_TAG_SEPARATION)
	var name_label := Label.new()
	name_label.text = _order_display_name(order, payload)
	name_label.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	name_label.set_meta(HudCraftingVocab.ORDER_NAME_META, index)
	name_row.add_child(name_label)
	var order_tribe_mark := HudCraftingVocab.for_tribe_mark(
		int(order.get(HudCraftingVocab.ORDER_FOR_TRIBE_KEY, 0)), maxi(count - made, 0), _payload_is_ward(payload))
	if order_tribe_mark != "":
		name_row.add_child(_for_tribe_label(order_tribe_mark))
	if bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)):
		name_row.add_child(_build_auto_tag(index))
	row.add_child(name_row)
	row.add_child(_build_order_priority_link(index, order))

	var minus := _queue_button(HudCraftingVocab.ORDER_COUNT_DECREMENT, "")
	_wire_count_decrement(minus, index, count, made)
	row.add_child(minus)
	var face := Label.new()
	face.text = HudCraftingVocab.ORDER_MADE_OF_COUNT_FORMAT % [made, count]
	face.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	face.custom_minimum_size = Vector2(HudCraftingVocab.ORDER_COUNT_WIDTH, 0.0)
	face.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	face.add_theme_color_override("font_color", HudStyle.INK)
	HudWidgets.set_label_tooltip(face, HudCraftingVocab.ORDER_COUNT_TOOLTIP)
	row.add_child(face)
	var plus := _queue_button(HudCraftingVocab.ORDER_COUNT_INCREMENT, "")
	_wire_count_increment(plus, index, count)
	row.add_child(plus)

	var raise := _queue_button(HudCraftingVocab.ORDER_RAISE_GLYPH, HudCraftingVocab.ORDER_RAISE_TOOLTIP)
	if index == HudCraftingVocab.ORDER_HEAD_INDEX:
		# The head has nowhere to go up to (the server refuses it). The button stays as an INVISIBLE,
		# dead placeholder so the ✕ column lines up down the queue — a bare gap of the nominal size does
		# not, the button's stylebox padding being wider than its minimum.
		raise.disabled = true
		raise.modulate = Color(1.0, 1.0, 1.0, 0.0)
		raise.mouse_filter = Control.MOUSE_FILTER_IGNORE
		raise.tooltip_text = ""
	else:
		raise.set_meta(HudCraftingVocab.ORDER_RAISE_META, index)
		raise.pressed.connect(func() -> void: order_raise_requested.emit(index))
	row.add_child(raise)

	var remove := _queue_button(HudCraftingVocab.ORDER_REMOVE_GLYPH,
		HudCraftingVocab.ORDER_REMOVE_TOOLTIP_DRAWN if drawn else HudCraftingVocab.ORDER_REMOVE_TOOLTIP_UNDRAWN)
	remove.set_meta(HudCraftingVocab.ORDER_REMOVE_META, index)
	remove.pressed.connect(func() -> void: order_remove_requested.emit(index))
	row.add_child(remove)
	wrap.add_child(row)

	# The meters: the crew bar, then the progress bar filling the rest of the line.
	var meters := HBoxContainer.new()
	meters.add_theme_constant_override("separation", HudCraftingVocab.QUEUE_ROW_SEPARATION)
	meters.add_child(_build_order_crew_bar(index, order, payload))
	var work_total := _order_work_total(order)
	var fraction := clampf(float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)) / work_total, 0.0, 1.0) \
		if work_total > 0.0 else 0.0
	var bar := _bar(fraction, HudStyle.SIGNAL, HudCraftingVocab.BENCH_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_STOP
	bar.tooltip_text = _order_progress_tooltip(order, work_total, payload)
	bar.set_meta(HudCraftingVocab.ORDER_PROGRESS_META, index)
	meters.add_child(bar)
	wrap.add_child(meters)

	var sub := Label.new()
	sub.text = _order_sub_text(order)
	sub.add_theme_font_size_override("font_size", HudCraftingVocab.ORDER_REASON_FONT_SIZE)
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub.custom_minimum_size = Vector2.ZERO
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.set_meta(HudCraftingVocab.ORDER_SUB_META, index)
	# A long refusal ("Every hand is needed first: 4 holding rows, 2 scouting") ellipsizes on one line;
	# the tooltip carries the whole sentence.
	sub.tooltip_text = sub.text
	sub.mouse_filter = Control.MOUSE_FILTER_PASS
	var blocked := String(order.get(HudCraftingVocab.ORDER_BLOCKED_REASON_KEY, ""))
	var severity := String(order.get(HudCraftingVocab.ORDER_BLOCKED_SEVERITY_KEY, ""))
	# **WHICH REFUSALS ARE SERIOUS IS THE SIM'S ANSWER**: `danger` keeps the alarm and `neutral` (no spare
	# hands this turn, the ordinary state one click after Make) reads quiet, both through the SAME
	# `REASON_COLORS` table the ledger's offer rows use.
	if blocked != "":
		sub.add_theme_color_override("font_color",
			HudCraftingVocab.REASON_COLORS.get(severity, HudCraftingVocab.REASON_COLOR_QUIET))
		sub.set_meta(HudCraftingVocab.ORDER_REASON_META, index)
	else:
		sub.add_theme_color_override("font_color", HudStyle.INK_DIM)
	# Longer than a line goes in the tooltip, with the forecast of what the stock cannot cover.
	var forecast := _shortfall_text(order.get(HudCraftingVocab.ORDER_SHORT_TO_FINISH_KEY, []))
	var sub_tip := sub.text
	if forecast != "":
		sub_tip = forecast if sub_tip == "" else HudCraftingVocab.ORDER_TOOLTIP_LINE_JOIN.join(
			PackedStringArray([sub_tip, forecast]))
	if sub_tip != "":
		sub.tooltip_text = sub_tip
		sub.mouse_filter = Control.MOUSE_FILTER_STOP
	if sub.text != "":
		wrap.add_child(sub)

	# **SKIP LIVES ON A WAITING AUTO HEAD** — Auto is on, the order the bench is stuck on (the head) is one
	# Auto queued, and what stops it is a shortage (`danger`): the crew prompt ("No spare hands") is
	# ignored by the server's skip check, so a link on it would be refused.
	if bool((bench as Dictionary).get(HudCraftingVocab.BENCH_AUTO_KEY, false)) \
			and index == HudCraftingVocab.ORDER_HEAD_INDEX \
			and bool(order.get(HudCraftingVocab.ORDER_AUTO_KEY, false)) \
			and blocked != "" and severity == HudCraftingVocab.SEVERITY_DANGER:
		wrap.add_child(_build_auto_skip_link())

	if _priority_order == index:
		# **REUSED, NEVER FORKED.** One builder keeps the bench's rank and a worked row's rank from growing
		# two faces for one property.
		wrap.add_child(HudWidgets.build_work_priority_picker(func(level: String) -> void:
			_commit_priority(index, level), HudWorkVocab.work_priority_of(
				order.get(HudCraftingVocab.ORDER_PRIORITY_KEY, HudWorkVocab.WORK_PRIORITY_NORMAL))))
	return pad

## The order's crew as the work strip's own bar: at the tool, by hand, and the room left under the cap.
func _build_order_crew_bar(index: int, order: Dictionary, payload: Dictionary) -> Control:
	var at_tool := int(order.get(HudCraftingVocab.ORDER_CREW_AT_TOOL_KEY, 0))
	var by_hand := int(order.get(HudCraftingVocab.ORDER_CREW_BY_HAND_KEY, 0))
	var cap := int(order.get(HudCraftingVocab.ORDER_CREW_CAP_KEY, 0))
	var room := maxi(cap - at_tool - by_hand, 0)
	var tool_id := String(order.get(HudCraftingVocab.ORDER_BENCH_TOOL_KEY, ""))
	var bar := CrewSplitMarks.build(0, at_tool, by_hand, _bench_tool_name(tool_id, payload), 0, false, 0, room)
	bar.custom_minimum_size.x = maxf(bar.custom_minimum_size.x, HudCraftingVocab.ORDER_CREW_BAR_WIDTH)
	bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar.set_meta(HudCraftingVocab.ORDER_CREW_BAR_META, index)
	return bar

## The bench tool's on-screen name — the recipe book's `display_name` of the recipe that makes it, lower-
## cased as the work strip words a kit (`3 with knapping kit`), else the id itself.
func _bench_tool_name(tool_id: String, payload: Dictionary) -> String:
	if tool_id == "":
		return ""
	for recipe_variant in payload.get(PAYLOAD_RECIPES, []):
		if not (recipe_variant is Dictionary):
			continue
		for output_variant in (recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_OUTPUTS_KEY, []):
			if output_variant is Dictionary and String((output_variant as Dictionary).get(
					HudCraftingVocab.RECIPE_OUTPUT_EQUIPMENT_ID_KEY, "")) == tool_id:
				var name := String((recipe_variant as Dictionary).get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
				if name != "":
					return name.to_lower()
	return tool_id

## `1.5 of 6 work · +1.0/turn · Teaching Weaving — every one finished teaches it.` — the figures the
## progress bar's face does not carry.
func _order_progress_tooltip(order: Dictionary, work_total: float, payload: Dictionary) -> String:
	var parts: Array[String] = [HudCraftingVocab.BENCH_PROGRESS_FORMAT % [
		float(order.get(HudCraftingVocab.ORDER_PROGRESS_KEY, 0.0)), work_total]]
	var rate := float(order.get(HudCraftingVocab.ORDER_RATE_PER_TURN_KEY, 0.0))
	if rate > 0.0:
		parts.append(HudCraftingVocab.BENCH_RATE_FORMAT % rate)
	var teaches := String(order.get(HudCraftingVocab.ORDER_TEACHES_KEY, ""))
	if teaches != "":
		parts.append(HudCraftingVocab.BENCH_TEACH_FORMAT % _craft_display_name(teaches, payload))
	return HudCraftingVocab.BENCH_SUB_SEPARATOR.join(parts)

## **THE NAME THE SIM PUBLISHED** (`display_name`), else the recipe book's `display_name` plus its `label`
## in the sim's own `full_name` shape, else the id.
func _order_display_name(order: Dictionary, payload: Dictionary) -> String:
	var published := String(order.get(HudCraftingVocab.ORDER_DISPLAY_NAME_KEY, ""))
	return published if published != "" else _order_name(order, payload)

## **A NAME BUILT FROM THE RECIPE BOOK** — `display_name` plus its `label` in the sim's own `full_name`
## shape, so the two cannot read differently for one recipe. An unknown recipe names itself by id.
func _order_name(order: Dictionary, payload: Dictionary) -> String:
	var recipe_id := String(order.get(HudCraftingVocab.ORDER_RECIPE_ID_KEY, ""))
	var recipe := _recipe_of(recipe_id, payload)
	var name := String(recipe.get(HudCraftingVocab.RECIPE_DISPLAY_NAME_KEY, ""))
	if name == "":
		return recipe_id
	var label := String(recipe.get(HudCraftingVocab.RECIPE_LABEL_KEY, ""))
	return name if label == "" else HudCraftingVocab.ORDER_NAME_WITH_LABEL_FORMAT % [name, label]

func _queue_button(glyph: String, tooltip: String) -> Button:
	var button := Button.new()
	button.text = glyph
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.custom_minimum_size = Vector2(HudCraftingVocab.QUEUE_BUTTON_SIZE, HudCraftingVocab.QUEUE_BUTTON_SIZE)
	button.add_theme_font_size_override("font_size", HudCraftingVocab.QUEUE_ROW_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	return button

# ---- the joins --------------------------------------------------------------

## The band's material batches, grouped by material id in wire order.
func _batches_by_material(band: Dictionary) -> Dictionary:
	var grouped := {}
	for batch_variant in band.get(HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY, []):
		if not (batch_variant is Dictionary):
			continue
		var batch: Dictionary = batch_variant
		var material_id := String(batch.get(HudCraftingVocab.BATCH_MATERIAL_ID_KEY, ""))
		if not grouped.has(material_id):
			grouped[material_id] = []
		grouped[material_id].append(batch)
	return grouped

## The band's equipment batches, grouped by item id in wire order. **ALL of them, not the first** — a
## band may hold one item at two grades, and the Owned cell gives each of them a line. **A row per item
## always arrives** — the sim publishes a `count: 0` row for every config item the band owns none of —
## so a lookup that misses means the item is not in the config at all, never that the band has none.
func _equipment_by_item(band: Dictionary) -> Dictionary:
	var by_item := {}
	for batch_variant in band.get(HudCraftingVocab.BAND_EQUIPMENT_BATCHES_KEY, []):
		if not (batch_variant is Dictionary):
			continue
		var batch: Dictionary = batch_variant
		var item_id := String(batch.get(HudCraftingVocab.EQUIPMENT_ITEM_ID_KEY, ""))
		if not by_item.has(item_id):
			by_item[item_id] = []
		by_item[item_id].append(batch)
	return by_item

func _batches_for(offer: Dictionary, batches_by_item: Dictionary) -> Array:
	var item_id := String(offer.get(HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY, ""))
	if item_id == "":
		return []
	return batches_by_item.get(item_id, [])

## The one batch the urgency SORT and the shrug test read — the item's first, in wire order. They are
## rankings over `life_severity` / `remaining`, i.e. over WEAR, and wear is the axis this panel does
## not report; the Owned cell reads every batch instead (`_batches_for`).
func _batch_for(offer: Dictionary, batches_by_item: Dictionary) -> Dictionary:
	var batches := _batches_for(offer, batches_by_item)
	return batches[0] if not batches.is_empty() else {}

func _recipe_of(recipe_id: String, payload: Dictionary) -> Dictionary:
	for recipe_variant in payload.get(PAYLOAD_RECIPES, []):
		if recipe_variant is Dictionary and String((recipe_variant as Dictionary).get(
				HudCraftingVocab.RECIPE_ID_KEY, "")) == recipe_id:
			return recipe_variant
	return {}

func _craft_track_of(craft_id: String, payload: Dictionary) -> Dictionary:
	for track_variant in payload.get(PAYLOAD_CRAFT_KNOWLEDGE, []):
		if track_variant is Dictionary and String((track_variant as Dictionary).get(
				HudCraftingVocab.CRAFT_KNOWLEDGE_CRAFT_ID_KEY, "")) == craft_id:
			return track_variant
	return {}

## A craft's name as the SIM spells it. `""` when the track has not been published, because a client
## that fell back to prettifying the id would invent a second spelling of the same craft.
func _craft_display_name(craft_id: String, payload: Dictionary) -> String:
	return String(_craft_track_of(craft_id, payload).get(
		HudCraftingVocab.CRAFT_KNOWLEDGE_DISPLAY_NAME_KEY, ""))

# ---- small builders ---------------------------------------------------------

func _zone_head(text: String) -> Label:
	var label := Label.new()
	label.text = text.to_upper()
	label.add_theme_font_size_override("font_size", HudCraftingVocab.ZONE_HEAD_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	return label

func _icon_button(glyph: String, tooltip: String) -> Button:
	var button := Button.new()
	button.text = glyph
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(HudCraftingVocab.ICON_BUTTON_SIZE, HudCraftingVocab.ICON_BUTTON_SIZE)
	button.add_theme_font_size_override("font_size", HudCraftingVocab.CHIP_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	return button

func _crew_button(glyph: String) -> Button:
	var button := Button.new()
	button.text = glyph
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(HudCraftingVocab.CREW_BUTTON_SIZE, HudCraftingVocab.CREW_BUTTON_SIZE)
	button.add_theme_font_size_override("font_size", HudCraftingVocab.CREW_BUTTON_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	return button

## A bordered chip — the shared `HudStyle.chip_stylebox`, so a tier and a characteristic read as
## members of the same family the selection card's chips belong to rather than as a lookalike.
func _chip(text: String, tint: Color, font_size: int) -> Control:
	var host := PanelContainer.new()
	host.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	# **SHRINK ON BOTH AXES.** The shared chip radius is far past the control's own height so the ends
	# are true semicircles — which is right at a chip's natural height and becomes an ELLIPSE the
	# moment a cell stretches it, and a table cell stretches everything it holds by default.
	host.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	host.add_theme_stylebox_override("panel", HudStyle.chip_stylebox(tint))
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", tint)
	host.add_child(label)
	return host

## A two-Panel bar: a track and a fill anchored to `fraction` of it. Drawn rather than glyphed
## because this one is a CONTINUOUS reading (a bench's progress, an item's remaining condition), where
## `HudFormat.meter_bar`'s block glyphs are the right tool for a rung count — the craft track above
## uses exactly that.
func _bar(fraction: float, color: Color, height: float) -> Control:
	var track := Panel.new()
	track.custom_minimum_size = Vector2(0.0, height)
	track.add_theme_stylebox_override("panel", _bar_stylebox(HudStyle.LINE_SOFT))
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := Panel.new()
	fill.add_theme_stylebox_override("panel", _bar_stylebox(color))
	fill.anchor_left = 0.0
	fill.anchor_top = 0.0
	fill.anchor_right = clampf(fraction, 0.0, 1.0)
	fill.anchor_bottom = 1.0
	fill.offset_left = 0.0
	fill.offset_top = 0.0
	fill.offset_right = 0.0
	fill.offset_bottom = 0.0
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(fill)
	return track

## A full-width hairline. `LINE` under a head, `LINE_SOFT` under a row — the same two weights the
## prototype's ledger draws, and both are `HudStyle`'s own.
func _rule(color: Color) -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS)
	var box := StyleBoxFlat.new()
	box.bg_color = color
	rule.add_theme_stylebox_override("panel", box)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule

func _bar_stylebox(color: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(HudCraftingVocab.BAR_CORNER_RADIUS)
	return box

func _empty_cell() -> Control:
	var label := Label.new()
	label.text = HudCraftingVocab.EMPTY_CELL
	label.add_theme_font_size_override("font_size", HudCraftingVocab.EMPTY_CELL_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	return label

## One ledger row's host: four cells, the first expanding, on a hairline that separates it from the
## next. The table is a column of these rather than a `GridContainer` because a GROUP HEAD spans the
## whole width and a grid cannot span.
func _ledger_row_container() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudCraftingVocab.COLUMN_SEPARATION)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return row

func _column_cell(content: Control, width: float, expand: bool) -> Control:
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_top", HudCraftingVocab.LEDGER_ROW_PADDING_V)
	host.add_theme_constant_override("margin_bottom", HudCraftingVocab.LEDGER_ROW_PADDING_V)
	if expand:
		host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		host.custom_minimum_size = Vector2(maxf(HudCraftingVocab.COMPACT_ITEM_MIN_WIDTH,
			_col_w(HudCraftingVocab.COLUMN_ITEM_MIN_WIDTH)), 0.0)
	else:
		host.size_flags_horizontal = Control.SIZE_FILL
		host.custom_minimum_size = Vector2(width, 0.0)
	host.add_child(content)
	return host

## One ledger column's width at the current scale (1.0 when the room holds the nominal table).
func _col_w(nominal: float) -> float:
	return floorf(nominal * _col_scale)

## The width of the two-zone table at its nominal columns: rail + seam + padded ledger, plus the card's
## own chrome and scrollbar gutter. A room at least this wide lays the table out as it always was.
func _nominal_table_width() -> float:
	var columns := HudCraftingVocab.COLUMN_ITEM_MIN_WIDTH + HudCraftingVocab.COLUMN_OWNED_WIDTH \
		+ HudCraftingVocab.COLUMN_COST_WIDTH + HudCraftingVocab.COLUMN_ACTION_WIDTH \
		+ 3.0 * HudCraftingVocab.COLUMN_SEPARATION
	var rail := HudCraftingVocab.RAIL_WIDTH + 2.0 * HudCraftingVocab.RAIL_PADDING_H
	var main := columns + 2.0 * HudCraftingVocab.MAIN_PADDING_H
	return rail + HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS + main \
		+ HudStyle.card_stylebox().get_minimum_size().x + _scroll_gutter()

## Pick the layout for `room_width`: side by side at nominal widths when it holds them, else the rail
## stacked over the ledger with the columns scaled to fit. Returns true when the choice changed.
func _apply_layout(room_width: float) -> bool:
	var stacked := room_width < _nominal_table_width()
	var scale := 1.0
	if stacked:
		var columns := HudCraftingVocab.COLUMN_ITEM_MIN_WIDTH + HudCraftingVocab.COLUMN_OWNED_WIDTH \
			+ HudCraftingVocab.COLUMN_COST_WIDTH + HudCraftingVocab.COLUMN_ACTION_WIDTH
		var avail := room_width - HudStyle.card_stylebox().get_minimum_size().x - _scroll_gutter() \
			- 2.0 * HudCraftingVocab.MAIN_PADDING_H - 3.0 * HudCraftingVocab.COLUMN_SEPARATION
		scale = clampf(avail / columns, HudCraftingVocab.COLUMN_MIN_SCALE, 1.0)
	var item_width := maxf(HudCraftingVocab.COMPACT_ITEM_MIN_WIDTH,
		floorf(HudCraftingVocab.COLUMN_ITEM_MIN_WIDTH * scale))
	if not stacked:
		var rail := HudCraftingVocab.RAIL_WIDTH + 2.0 * HudCraftingVocab.RAIL_PADDING_H \
			+ HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS
		item_width = room_width - HudStyle.card_stylebox().get_minimum_size().x - _scroll_gutter() - rail \
			- 2.0 * HudCraftingVocab.MAIN_PADDING_H - 3.0 * HudCraftingVocab.COLUMN_SEPARATION \
			- HudCraftingVocab.COLUMN_OWNED_WIDTH - HudCraftingVocab.COLUMN_COST_WIDTH \
			- HudCraftingVocab.COLUMN_ACTION_WIDTH
	var changed := stacked != _stacked or not is_equal_approx(scale, _col_scale) \
		or not is_equal_approx(item_width, _item_wrap_width)
	_stacked = stacked
	_col_scale = scale
	_item_wrap_width = item_width
	if _zones != null:
		_zones.vertical = stacked
		_rail.custom_minimum_size = Vector2(0.0 if stacked else HudCraftingVocab.RAIL_WIDTH, 0.0)
		_seam.custom_minimum_size = Vector2(0.0, HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS) if stacked \
			else Vector2(HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS, 0.0)
	return changed

## Wrap a label that is wider than `width` to `CELL_MAX_LINES` at that DEFINITE width (a wrapping label with no
## width of its own measures one character wide and tall), ending in an ellipsis past them with the full text as its tooltip.
func _clip_label(label: Label, width: float) -> void:
	var wraps := label.autowrap_mode != TextServer.AUTOWRAP_OFF
	if not wraps and label.get_combined_minimum_size().x <= width:
		return
	label.custom_minimum_size.x = width
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.max_lines_visible = HudCraftingVocab.CELL_MAX_LINES
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if label.tooltip_text == "":
		HudWidgets.set_label_tooltip(label, label.text)

func _wrap_padded(content: Control, padding_h: int, padding_v: int) -> MarginContainer:
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_left", padding_h)
	host.add_theme_constant_override("margin_right", padding_h)
	host.add_theme_constant_override("margin_top", padding_v)
	host.add_theme_constant_override("margin_bottom", padding_v)
	host.add_child(content)
	return host

## The forecast line: the sim's published `short` rows, one `Short X material` part each, joined, then
## `tail_format` once when given (`%s` is the joined parts; `%d` takes `count`). Empty rows → "".
## Rendering only — the numbers are never summed or recomputed here.
func _shortfall_text(rows: Variant, tail_format: String = "", count: int = 0) -> String:
	if not (rows is Array):
		return ""
	var parts: Array[String] = []
	for row_variant in rows:
		if row_variant is Dictionary:
			var row: Dictionary = row_variant
			parts.append(HudCraftingVocab.SHORTFALL_PART_FORMAT % [
				String.num(float(row.get(HudCraftingVocab.SHORTFALL_SHORT_KEY, 0.0)), HudCraftingVocab.SHORTFALL_DECIMALS),
				String(row.get(HudCraftingVocab.SHORTFALL_MATERIAL_ID_KEY, ""))])
	if parts.is_empty():
		return ""
	var joined := HudCraftingVocab.SHORTFALL_PART_SEPARATOR.join(parts)
	if tail_format == "":
		return joined
	return tail_format % [joined, count] if tail_format.contains("%d") else tail_format % joined

## One muted forecast label: ellipsis when it overflows, the full text in its tooltip so nothing is lost.
func _forecast_label(text: String, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.tooltip_text = text
	return label

## A cost/output amount, whole where it is whole — a recipe asking for 12 fibre should not say 12.0.
func _amount_text(amount: float) -> String:
	if absf(amount - roundf(amount)) < HudCraftingVocab.COST_WHOLE_EPSILON:
		return str(int(roundf(amount)))
	return String.num(amount, HudCraftingVocab.COST_AMOUNT_DECIMALS)

# ---- geometry ---------------------------------------------------------------

## The room the card may use. Unlike the work inspector this panel is not anchored to another card —
## it is its own surface and is centred in what is left.
##
## **"WHAT IS LEFT" IS THE ROOM NOTHING ELSE HAS CLAIMED, NOT THE RAW VIEWPORT.** Two different
## neighbours can take it away. A docked panel RESERVES a strip of one screen edge and the map and
## the HUD both live in the remainder; the event bar reserves nothing but is DRAWN over a band of
## its edge. A card measured against the whole window grows over the first and under the second —
## both were reported in play, the second as the panel's own title drawn through a top-docked bar.
## `AutoSizingPanel.room_bounds` is the one seam for both: the controller hands the panel the HUD's
## `FloatingRoom`, which is `LayoutRoot` (inset by every reservation) pulled further off every
## overlay, and `available_room` applies this panel's own clearance to it.
func _room() -> Rect2:
	return available_room(HudCraftingVocab.VIEWPORT_MARGIN)

func _place() -> void:
	var room := _room()
	position = Vector2(
		room.position.x + maxf((room.size.x - size.x) * 0.5, 0.0),
		room.position.y + maxf((room.size.y - size.y) * 0.5, 0.0))

func _header_height() -> float:
	if _header == null:
		return 0.0
	return _header.get_combined_minimum_size().y + HudCraftingVocab.COLUMN_SEPARATOR_THICKNESS

## The room the vertical scrollbar needs, whether or not it is currently shown. Reserved
## unconditionally: the ceiling here is the VIEWPORT, so a taller or shorter window turns the internal
## scrollbar on and off, and a gutter reserved only while scrolling would jump the card's width.
func _scroll_gutter() -> float:
	if _scroll == null:
		return 0.0
	return _scroll.get_v_scroll_bar().get_combined_minimum_size().x
