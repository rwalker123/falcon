extends AutoSizingPanel
class_name StartingLoadoutPanel

## **THE OUTFITTING PICKER** (issue #629) — the screen a band is composed on, AFTER the player has
## seen the generated map. A spawning band owns nothing at all (`equipment.json` ships
## `start_stock_fraction: 0.0` and no material declares a start stock), so this window is the ONE
## source of a campaign's starting gear and material.
##
## **IT DRAWS ONE BAND'S WINDOW, AND THERE CAN BE SEVERAL.** Every band gets one — the spawned band's
## GRANT, whose picks mint, and a TAKE on the home band for every splinter a split makes, whose picks
## move gear out of that band's ledger. `PAYLOAD_IS_TAKE` is which, and the only difference on screen
## is what the subtitle says; the band switcher across the header is how the player reaches the other
## card.
##
## **IT DRAWS WHAT THE BAND HOLDS, AND EVERY PRESS ORDERS.** The sim applies a band's default outfit
## when it makes the band, so the rows are gear the band has; a stepper press emits the whole
## allocation as the controller's own command on the spot. There is no draft here and no deferred
## commit — the footer control closes the card and sends nothing.
##
## **IT IS A READOUT AND A WRITE SURFACE AT ONCE, AND THE READOUT IS THE POINT.** ONE carry meter
## heads the card (#732): kits and resources come out of the same packs — gear in hands, and a pile to
## build gear FROM — and the third column is the only place a player can see what the pile is
## actually worth. Its counts answer *"how many could I make if I spent the whole pile on
## this one thing"*, never a simultaneous build plan — which the column's own head says by naming its
## subject, the `×N` beside each row being the rest of the explanation.
##
## **NOTHING HERE IS BLOCKING.** The window closing is the SIM's business — it shuts on the first
## turn advance whether or not an order was sent — so this panel warns and never prevents. It is
## DISMISSIBLE (the player has to be able to pan, zoom and read tiles before committing) and comes
## back through its own reopen pill and through the turn orb's row. `End Turn` is untouched.
##
## **`open` IS NOT A SUCCESS SIGNAL.** An apply is a REPLACEMENT, so an accepted order leaves the
## window open. A refusal reaches the card as an event row the controller reads and hands down as
## `PAYLOAD_REFUSAL`; `StartingLoadoutController`'s ⛔ blocks are the contract — nothing here may infer
## an outcome from `open`.
##
## **THIS IS THE FREE-FLOATING CASE, hence `AutoSizingPanel`**
## (`.claude/rules/client/panel-framework.md`): the card is measured against the ROOM — the viewport
## minus every reserved edge strip and every overlay — so `PanelCard` + `DockScrollFit` is the wrong
## half of the pair and would misbehave silently. Both axes are fitted explicitly because this node
## is a plain `Control` and no child's minimum ever reaches it.
##
## **THREE ARRANGEMENTS OF THE SAME THREE COLUMNS, CHOSEN BY THE ROOM** (`Arrangement`): across; kits
## and resources across with the builds full width beneath; all three stacked. The choice compares the
## room with the columns' own minimum widths plus the card's chrome, never a trial layout, and is made
## again whenever the room changes. In the two narrow ones the header's and footer's rows wrap.
##
## **ONE NODE CARRIES BOTH STATES.** The card and the reopen pill are two children of this panel and
## exactly one is visible; the fit measures whichever is showing and `_place` puts the card in the
## middle of the room and the pill at the top of it. A second free-floating node for the pill would
## be a second thing to place, to fit and to tear down on a world rebuild.
##
## The words, the wire keys and the measured geometry live in `HudLoadoutVocab`; the ARITHMETIC (what
## a pile builds, what the carry has left) lives in `StartingLoadoutController`, which is also the
## only thing that holds the allocation. This panel renders a payload and emits intents.

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")

## The ✕ was pressed — put the card away, leave the window open.
signal dismissed
## The reopen pill was pressed.
signal reopened
## A band tab was pressed: render THAT band's window instead. Emitted for the subject's own tab too —
## the controller's `open_band` is idempotent, and suppressing it here would put the decision about
## what a press means in the renderer.
signal band_selected(band_id: int)
## A kit's stepper moved: the kit's id and the count it should now stand at. **The panel never
## clamps** — the controller owns the carry and answers with a fresh payload.
signal kit_count_changed(kit_id: String, count: int)
## A material's stepper moved, in units.
signal material_units_changed(material_id: String, units: int)
## "Outfit for my work" was pressed. The controller computes the fill and owns its clamp.
signal outfit_requested
## What the card covers may have changed: it was shown, hidden, moved or resized, or a fit ended.
signal cover_changed

# ---- the render payload's keys (this panel's contract with its controller) ----------------------

## The card's own head — `Outfit <band>`, composed by the controller so the words stay in the vocab
## leaf and the band's NAME stays with the client's one naming rule.
const PAYLOAD_TITLE := "title"
## …and the line under it, which is where a take says the gear comes out of the home band.
const PAYLOAD_SUBTITLE := "subtitle"
## `[{band_id, label, subject}]` — every band with an open window, in the roster's own order. **The
## switcher is drawn only for two or more**: naming the only band there is teaches nothing and costs
## a row.
const PAYLOAD_BANDS := "bands"
## ⛔ **WHICH WINDOW THIS IS.** `false` is the GRANT — picks that mint. `true` is a TAKE on the home
## band: the picks move gear out of that band's ledger, each row also capped by what it can supply.
## Both read the same carry meter.
const PAYLOAD_IS_TAKE := "is_take"
## The home band's name on a take (`""` on a grant) — the subtitle's chip, and every take bar's words.
const PAYLOAD_PARENT_NAME := "parent_name"
## This card's own band's name, for the take legend's `<band> takes`.
const PAYLOAD_SUBJECT_NAME := "subject_name"
## `[{id, display_name, jobs, uses, count, can_add}]` — the kit roster in the config's own order,
## `none` already excluded, each row carrying the count it currently stands at.
##
## ⛔ **`can_add` IS PER ROW BECAUSE A TAKE'S CAP IS PER ITEM.** `sled` is used by both `big_game` and
## `trapping`, so one row can be exhausted while the next is still free — the panel never re-derives
## it from the meter, which on a take is a sum over items no single row is bounded by.
const PAYLOAD_KITS := "kits"
## `[{id, label, color, units, load, can_add}]` — one row per material this window may
## pick, in the published order, each already carrying its swatch so the legend and the recipe rows
## cannot resolve a different one. `load` is the row's share of the carry bar.
const PAYLOAD_MATERIALS := "materials"
## `[{id, display_name, work, count, inputs}]` — the craftable recipes, reachable first, where
## `inputs` is `[{material_id, amount, color}]`.
const PAYLOAD_RECIPES := "recipes"
## ⛔ **THE ONE CARRY METER** (#732) — `{spent, total, kit_load}` in food-unit load: what the order
## weighs, the window's `carry_capacity`, and the kits' share of `spent` (the bar's kit segment; each
## material row carries its own `load`). It replaced the kit meter and the material meter.
const PAYLOAD_CARRY := "carry"
## The line saying this band's last order was REFUSED, already composed — or `""`, which draws nothing.
## The controller owns when it shows and when it clears; the panel only puts it under the band's head.
const PAYLOAD_REFUSAL := "refusal"
## `{enabled, tooltip}` for the "Outfit for my work" button: whether it can act, and why not when it cannot.
const PAYLOAD_OUTFIT := "outfit"
const OUTFIT_ENABLED := "enabled"
const OUTFIT_TOOLTIP := "tooltip"
const BUDGET_SPENT := "spent"
const BUDGET_TOTAL := "total"
const CARRY_KIT_LOAD := "kit_load"
## The food's share of the carry, in load — its own segment of the bar.
const CARRY_FOOD_LOAD := "food_load"
## The free room, signed — `StartingLoadoutController._free_room`, the same figure the orb reads.
const CARRY_FREE := "free"
## The lightest thing a `+` can add — what decides whether a remainder under one unit is printed.
const CARRY_LIGHTEST := "lightest"
## ⛔ **THE SPLIT'S FOOD** — `{brought, share}` in load, or `{}` on a window that brings none. Drawn as
## one plain line under the meter, plus one amber hint while `brought` is under `share`: two lines at
## most, and the controller has already chosen between the wire's figure and the order's preview.
const PAYLOAD_FOOD := "food"
const FOOD_BROUGHT := "brought"
const FOOD_SHARE := "share"
const FOOD_FIXED := "fixed"

## How the three columns are laid out: see the class docstring.
enum Arrangement { THREE_ACROSS, TWO_OVER_ONE, STACKED }

## How many open windows it takes before the band switcher earns its row. One window is the ordinary
## case and a tab naming the only band there is says nothing the title does not.
const BAND_TABS_MIN_ROWS := 2

var _card: PanelContainer = null
var _pill: Button = null
## The big view covers the map, so the pill is put away under it.
var _covered := false
var _scroll: ScrollContainer = null
var _body: VBoxContainer = null
var _header: VBoxContainer = null
var _columns: BoxContainer = null
var _footer: HBoxContainer = null
var _fit_pending: bool = false
var _arrangement: Arrangement = Arrangement.THREE_ACROSS
## The three columns' minimum widths (kits, resources, builds), measured at the last build.
var _column_widths: Array[float] = []

## The last payload rendered, so a re-fit after a room change has something to measure.
var _payload: Dictionary = {}

func _ready() -> void:
	super()
	name = "StartingLoadoutPanel"
	# The panel eats its own clicks and only its own: a press on a stepper must never also select the
	# hex behind it, and a press one pixel outside must still reach `MapView._unhandled_input`.
	mouse_filter = Control.MOUSE_FILTER_STOP
	target_width = HudLoadoutVocab.PANEL_WIDTH
	min_height = HudLoadoutVocab.PANEL_MIN_HEIGHT
	bottom_margin = HudLoadoutVocab.VIEWPORT_MARGIN
	# `_place()` centres the CARD in its room, so the height fit's ceiling is the room's whole height
	# and is taken off the room rect — the card is never moved in order to be measured.
	centred_in_room = true
	visible = false

	_card = PanelContainer.new()
	_card.name = "LoadoutCard"
	_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	_card.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	add_child(_card)
	for node: Control in [self, _card]:
		node.visibility_changed.connect(cover_changed.emit)
		node.item_rect_changed.connect(cover_changed.emit)

	var column := VBoxContainer.new()
	column.name = "LoadoutColumn"
	column.add_theme_constant_override("separation", 0)
	_card.add_child(column)

	_header = VBoxContainer.new()
	_header.name = "LoadoutHeader"
	_header.add_theme_constant_override("separation", HudLoadoutVocab.BUDGET_ROW_SEPARATION)
	column.add_child(_wrap_padded(_header,
		HudLoadoutVocab.HEADER_PADDING_H, HudLoadoutVocab.HEADER_PADDING_V))
	column.add_child(_rule(HudStyle.LINE))

	# ONE scroll around the three columns, for `KnowledgePanel`'s reason: this card is measured
	# against real room, and a short window genuinely can leave less of it than nine kit rows need.
	_scroll = ScrollContainer.new()
	_scroll.name = "LoadoutScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.name = "LoadoutBody"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_body)

	_columns = BoxContainer.new()
	_columns.name = "LoadoutColumns"
	_columns.add_theme_constant_override("separation", HudLoadoutVocab.COLUMN_SEPARATION)
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var columns_host := _wrap_padded(_columns,
		HudLoadoutVocab.COLUMNS_PADDING_H, HudLoadoutVocab.COLUMNS_PADDING_V)
	columns_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(columns_host)

	column.add_child(_rule(HudStyle.LINE))
	_footer = HBoxContainer.new()
	_footer.name = "LoadoutFooter"
	_footer.add_theme_constant_override("separation", HudLoadoutVocab.FOOTER_SEPARATION)
	column.add_child(_wrap_padded(_footer,
		HudLoadoutVocab.FOOTER_PADDING_H, HudLoadoutVocab.FOOTER_PADDING_V))

	# The dismissed state. A child of this panel rather than a second free-floating node, so one fit
	# and one placement serve both states — see the docstring.
	_pill = Button.new()
	_pill.name = "LoadoutReopenPill"
	_pill.text = HudLoadoutVocab.REOPEN_LABEL
	_pill.tooltip_text = HudLoadoutVocab.REOPEN_TOOLTIP
	_pill.focus_mode = Control.FOCUS_NONE
	_pill.visible = false
	# It FILLS the panel, and the collapsed fit shrinks the panel to the pill's own minimum — which
	# together are what centre it. Left at its natural size inside a card-width panel it would sit at
	# that panel's top-LEFT corner, a third of a screen off centre, while every measurement said it
	# was placed correctly.
	_pill.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pill.add_theme_font_size_override("font_size", HudLoadoutVocab.REOPEN_FONT_SIZE)
	HudStyle.apply_button(_pill, "primary")
	# The pennant is the symbols family's `flag` art in the pill's own ink; the glyph stays in
	# `REOPEN_LABEL` and is the face if the art is missing.
	if SymbolSprites.apply_button_icon(_pill, HudLoadoutVocab.REOPEN_FONT_SIZE,
			HudStyle.button_font_color("primary"), SymbolSprites.KEY_FLAG):
		_pill.text = HudLoadoutVocab.REOPEN_LABEL.trim_prefix(SymbolSprites.glyph_for(SymbolSprites.KEY_FLAG)).strip_edges()
		_pill.add_theme_constant_override("h_separation", SymbolSprites.MARK_GAP_PX * 2)
	_pill.pressed.connect(func() -> void: reopened.emit())
	add_child(_pill)

# ---- public API -------------------------------------------------------------

## Rebuild the card against `payload` (see the `PAYLOAD_*` keys) and show it EXPANDED.
func render(payload: Dictionary) -> void:
	_payload = payload
	_card.visible = true
	_pill.visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_rebuild()
	# **VISIBLE BEFORE THE FIT, and that is load-bearing**: `Container._sort_children` early-returns
	# on a hidden subtree, so a card kept hidden until it had been measured would never lay its
	# content out and would measure the unwrapped lower bound forever.
	visible = true
	# …and it shows at its NOMINAL width BEFORE the frame it is measured in, so the height read a frame
	# from now is a function of the width the content was actually laid out at. The test is the width
	# itself rather than `has_fitted_width()`, because a card returning from the COLLAPSED state is
	# fitted — to the reopen pill — and measuring three columns at a pill's width reports the wrapping
	# of a layout that is about to be thrown away.
	target_width = minf(HudLoadoutVocab.PANEL_WIDTH, _room().size.x)
	if _fitted_width < target_width:
		fit_width(0.0, 0.0)
	refit()

## Build the header, the columns (in the arrangement this room takes) and the footer from the payload.
func _rebuild() -> void:
	HudWidgets.clear_children(_header)
	HudWidgets.clear_children(_columns)
	HudWidgets.clear_children(_footer)
	var columns: Array[Control] = [_build_kits_column(_payload), _build_materials_column(_payload),
		_build_recipes_column(_payload)]
	# Measured IN THE TREE and before arranging: a column's minimum does not depend on its neighbours.
	_column_widths.clear()
	for column in columns:
		_columns.add_child(column)
		_column_widths.append(column.get_combined_minimum_size().x)
	for column in columns:
		_columns.remove_child(column)
	_arrangement = _arrangement_for(_column_widths)
	_arrange(columns)
	_build_header()
	_build_footer()

## The widest arrangement the room holds, off the columns' minimum widths plus the chrome around them.
func _arrangement_for(widths: Array[float]) -> Arrangement:
	var room := _room().size.x
	var chrome := HudStyle.card_stylebox().get_minimum_size().x + _scroll_gutter() \
		+ 2.0 * HudLoadoutVocab.COLUMNS_PADDING_H
	var seam := HudLoadoutVocab.COLUMN_SEAM_THICKNESS + 2.0 * HudLoadoutVocab.COLUMN_SEPARATION
	if widths[0] + widths[1] + widths[2] + 2.0 * seam + chrome <= room:
		return Arrangement.THREE_ACROSS
	if widths[0] + widths[1] + seam + chrome <= room:
		return Arrangement.TWO_OVER_ONE
	return Arrangement.STACKED

func _arrange(columns: Array[Control]) -> void:
	_columns.vertical = _arrangement != Arrangement.THREE_ACROSS
	match _arrangement:
		Arrangement.THREE_ACROSS:
			_columns.add_child(columns[0])
			_columns.add_child(_column_seam())
			_columns.add_child(columns[1])
			_columns.add_child(_column_seam())
			_columns.add_child(columns[2])
		Arrangement.TWO_OVER_ONE:
			var pair := HBoxContainer.new()
			pair.add_theme_constant_override("separation", HudLoadoutVocab.COLUMN_SEPARATION)
			pair.add_child(columns[0])
			pair.add_child(_column_seam())
			pair.add_child(columns[1])
			_columns.add_child(pair)
			_columns.add_child(_rule(HudStyle.LINE))
			_columns.add_child(columns[2])
		Arrangement.STACKED:
			_columns.add_child(columns[0])
			_columns.add_child(_rule(HudStyle.LINE))
			_columns.add_child(columns[1])
			_columns.add_child(_rule(HudStyle.LINE))
			_columns.add_child(columns[2])

## True while the card is narrower than three across, so the rows above and below the columns wrap.
func _is_narrow() -> bool:
	return _arrangement != Arrangement.THREE_ACROSS

## Whether the room has moved past a threshold since the card was built.
func _arrangement_is_stale() -> bool:
	return _card.visible and not _column_widths.is_empty() \
		and _arrangement_for(_column_widths) != _arrangement

## Put the card away and leave the reopen pill in its place. **NOT `dismiss()`** — the window is
## still open as far as the sim is concerned, and the name has to say which of the two states this
## is; `close()` is the one that takes the whole surface off screen.
func collapse() -> void:
	_card.visible = false
	visible = true
	set_covered(_covered)
	if _scroll != null:
		_scroll.scroll_vertical = 0
	refit()

## Hides the collapsed pill while the big view is open. The expanded card is a stage surface and is left alone.
func set_covered(covered: bool) -> void:
	_covered = covered
	if _card.visible:
		return
	_pill.visible = not covered
	mouse_filter = Control.MOUSE_FILTER_IGNORE if covered else Control.MOUSE_FILTER_STOP

## The window has shut (the sim says `open == false`, or the world was rebuilt). Everything goes.
func close() -> void:
	visible = false
	_card.visible = false
	_pill.visible = false
	_payload = {}
	if _scroll != null:
		_scroll.scroll_vertical = 0
	HudWidgets.clear_children(_header)
	HudWidgets.clear_children(_columns)
	HudWidgets.clear_children(_footer)

func is_open() -> bool:
	return visible

## True while the full card is showing (as opposed to the reopen pill).
func is_expanded() -> bool:
	return visible and _card != null and _card.visible

## True while a fit is in flight: the card's rect is not yet the one it will be drawn at.
func is_fit_pending() -> bool:
	return _fit_pending

## The `PanelContainer` that DRAWS the card. A real Container, so its combined minimum is the honest
## measure of whether the card is holding its content or quietly growing out of itself.
func card() -> PanelContainer:
	return _card

## The reopen pill, for the harnesses' assertions.
func reopen_pill() -> Button:
	return _pill

## Re-fit to content and re-place, across TWO frames.
##
## **FRAME ONE waits for the rebuilt body to be laid out at all**; a measurement taken in the same
## frame the body was rebuilt reports the PREVIOUS content's wrapping.
##
## ⛔ **FRAME TWO IS THE ONE THAT IS EASY TO LEAVE OUT, AND IT IS WHY THE HEIGHT IS READ AFTER THE
## WIDTH FIT RATHER THAN BESIDE IT.** `fit_width` resolves the card to its content's width, which is
## NOT `target_width` — the three columns want 916 against a 900 nominal — and applying a width does
## not lay the body out; the container sorts on the next layout pass. So a height read in the same
## pass is the wrapping of a column that no longer exists, and this card is full of `AUTOWRAP_WORD_SMART`
## labels (the subtitle, both column notes, every empty notice) whose minimum HEIGHT is a function of
## the width they were last laid out at. Measured against a stale narrow width they report close to
## one word per line, which is a card hundreds of pixels taller than its content with all of it as
## dead space under the columns.
##
## **`ComposeSheet.refit` shipped exactly this bug** and was fixed exactly this way — see
## `.claude/rules/client/harness-ui-preview.md` → "a latent fit race was fixed". It is repeated here
## rather than shared because the two cards have different chrome and different collapsed states.
##
## `_fit_pending` spans BOTH frames, so a re-entrant `refit()` cannot interleave halves; every exit
## path clears it.
func refit() -> void:
	if not visible or _fit_pending or _body == null:
		return
	_fit_pending = true
	# Before the first frame, so a re-arranged body gets both frames of the discipline above.
	if _arrangement_is_stale():
		_rebuild()
	await get_tree().process_frame
	if not visible or _body == null:
		_end_fit()
		return
	if _fit_collapsed():
		_end_fit()
		return
	_fit_expanded_width()
	await get_tree().process_frame
	_fit_pending = false
	# Listeners run after this method returns (their work is deferred), so they read the fitted rect.
	cover_changed.emit()
	if not visible or _body == null:
		return
	# **RE-CHECKED, because the card can be dismissed BETWEEN the two frames** — the collapse's own
	# `refit()` was dropped by `_fit_pending`, so this is the call that has to notice. Without it the
	# pill would be left wearing a 900px panel, which is the state the collapsed branch exists to
	# prevent.
	if _fit_collapsed():
		return
	_fit_expanded_height()
	# A room that moved while this fit was in flight had its own `refit()` dropped.
	if _arrangement_is_stale():
		refit()

func _end_fit() -> void:
	_fit_pending = false
	cover_changed.emit()

## The COLLAPSED fit — the reopen pill and nothing else. Answers whether it applied, so both frames of
## `refit` can ask the same question and get the same answer.
func _fit_collapsed() -> bool:
	if _card.visible:
		return false
	var room := _room()
	# The collapsed state is a BUTTON, and it brings its own minimum — no card chrome, no scroll
	# gutter and no nominal width, or the pill would be dressed in 900px of invisible panel that
	# still eats every click behind it.
	var pill_min := _pill.get_combined_minimum_size()
	# **THE NOMINAL WIDTH MOVES WITH THE STATE.** `fit_width` never resolves below `target_width`, so
	# leaving it at the card's would keep the collapsed panel a full card wide with the pill drawn in
	# its corner.
	target_width = pill_min.x
	max_width = maxf(room.size.x, pill_min.x)
	fit_width(pill_min.x, 0.0)
	max_height = room.size.y
	min_height = pill_min.y
	fit_to_content(pill_min.y, 0.0)
	_place()
	return true

func _fit_expanded_width() -> void:
	var room := _room()
	min_height = HudLoadoutVocab.PANEL_MIN_HEIGHT
	# Never wider than the stage: the nominal width yields to a narrower room.
	target_width = minf(HudLoadoutVocab.PANEL_WIDTH, room.size.x)
	max_width = room.size.x
	fit_width(_body.get_combined_minimum_size().x,
		HudStyle.card_stylebox().get_minimum_size().x + _scroll_gutter())

func _fit_expanded_height() -> void:
	var room := _room()
	# The height fit's ceiling is the WHOLE room and the card does not move to be measured —
	# `centred_in_room` is how the base class is told so.
	max_height = room.size.y
	fit_to_content(_body.get_combined_minimum_size().y + _chrome_height(),
		HudStyle.card_stylebox().get_minimum_size().y, _scroll)
	# ⛔ **RE-SORT THE CARD, OR ITS COLUMN KEEPS A HEIGHT FROM A FRAME THAT NO LONGER EXISTS.** A render
	# rebuilds every autowrapping label, and on the frame they are mounted they report their minimum
	# height at a width of nothing — measured, the header asks 712px where it settles at 199 and the
	# body 1083 where it settles at 556. If the card sorts on that frame it hands its column that
	# inflated height (1857px in an 839px card). When the labels settle the column's minimum falls
	# back, but the card is not re-sorted: its own size has not changed, so no resize reaches it, and a
	# shrinking child minimum does not do it either. The column keeps 1857px, the scroll's expand flag
	# takes the excess (1596px) and the footer is laid out past the card's bottom edge, for good. It
	# happens when a render lands on the very frame the previous fit finished — the press-settle-press
	# cadence of a player clicking a stepper. The height read here is the settled one, so this is the
	# point to have the card lay its column out against it.
	_card.queue_sort()
	_place()

# ---- header -----------------------------------------------------------------

func _build_header() -> void:
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", HudLoadoutVocab.HEADER_SEPARATION)
	var title := Label.new()
	title.text = String(_payload.get(PAYLOAD_TITLE, HudLoadoutVocab.PANEL_TITLE)).to_upper()
	title.add_theme_font_size_override("font_size", HudLoadoutVocab.TITLE_FONT_SIZE)
	title.add_theme_color_override("font_color", HudStyle.INK)
	title_row.add_child(title)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(spacer)

	var dismiss := Button.new()
	dismiss.text = HudLoadoutVocab.DISMISS_GLYPH
	dismiss.tooltip_text = HudLoadoutVocab.DISMISS_TOOLTIP
	dismiss.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(dismiss, "ghost")
	dismiss.pressed.connect(func() -> void: dismissed.emit())
	title_row.add_child(dismiss)
	_header.add_child(title_row)

	_build_subtitle()
	_build_band_tabs()
	_header.add_child(_carry_meter(_payload.get(PAYLOAD_CARRY, {}),
		_payload.get(PAYLOAD_MATERIALS, []), _payload.get(PAYLOAD_FOOD, {})))
	_build_refusal_line()

## The line under the title. A grant says what the people carry; a take says *"What they take from"*
## and follows it with the home band in a chip — the one fact that separates the two windows.
func _build_subtitle() -> void:
	var text := String(_payload.get(PAYLOAD_SUBTITLE, HudLoadoutVocab.PANEL_SUBTITLE))
	var parent_name := _parent_name()
	if not bool(_payload.get(PAYLOAD_IS_TAKE, false)) or parent_name.is_empty():
		_header.add_child(_caption(text, HudStyle.INK_DIM, HudLoadoutVocab.SUBTITLE_FONT_SIZE, true))
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudLoadoutVocab.NOTE_SEPARATION)
	row.add_child(_caption(text, HudStyle.INK_DIM, HudLoadoutVocab.SUBTITLE_FONT_SIZE))
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override("panel", HudStyle.chip_stylebox(HudStyle.INK_DIM))
	chip.set_meta(HudLoadoutVocab.PARENT_CHIP_META, true)
	chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var name_label := _caption(parent_name, HudStyle.INK, HudLoadoutVocab.CHIP_FONT_SIZE)
	chip.add_child(name_label)
	row.add_child(chip)
	_header.add_child(row)

func _parent_name() -> String:
	return String(_payload.get(PAYLOAD_PARENT_NAME, ""))

## The food's legend text — `{text, short}`, `short` while a splinter brings less than its share (the
## "fewer tools" line then follows under the bar). See `HudLoadoutVocab.FOOD_BROUGHT_FORMAT` for why
## nothing here is amber.
func _food_text(food: Dictionary) -> Dictionary:
	var brought := float(food.get(FOOD_BROUGHT, 0.0))
	var share := float(food.get(FOOD_SHARE, 0.0))
	var text := HudLoadoutVocab.FOOD_FIXED_FORMAT % HudLoadoutVocab.whole_amount(brought)
	var short := false
	if not bool(food.get(FOOD_FIXED, false)):
		# Whole numbers, and the clause follows the PRINTED pair: what is brought floors (it is short of
		# the share by the room the goods took) and the share rounds, so the line never reads
		# "26 of 26" beside "fewer tools leave room for more".
		var brought_text := HudLoadoutVocab.whole_free(brought)
		var share_text := HudLoadoutVocab.whole_amount(share)
		if brought >= share - HudLoadoutVocab.CARRY_EPSILON:
			brought_text = share_text
		text = HudLoadoutVocab.FOOD_BROUGHT_FORMAT % [brought_text, share_text]
		short = brought_text != share_text
	return {"text": text, "short": short}

## **THE SIM REFUSED THIS BAND'S LAST ORDER, AND THE CARD SAYS SO** — the last thing in the head, so it
## sits directly above the columns whose picks it has just reset. Drawn in warning ink.
##
## ⛔ **TWO LINES AT MOST.** The reason is the sim's own sentence and its length is not this card's to
## choose, so a longer one is ellipsized on its second line and carried WHOLE on the tooltip — the
## text is truncated, never lost.
func _build_refusal_line() -> void:
	var text := String(_payload.get(PAYLOAD_REFUSAL, ""))
	if text.is_empty():
		return
	var line := _caption(text, HudStyle.WARN, HudLoadoutVocab.REFUSAL_FONT_SIZE, true)
	line.max_lines_visible = HudLoadoutVocab.REFUSAL_MAX_LINES
	line.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.set_meta(HudLoadoutVocab.REFUSAL_LINE_META, true)
	HudWidgets.set_label_tooltip(line, text)
	_header.add_child(line)

## **THE SWITCHER — one of the two ways to a second band's card**, the other being that band's own turn
## orb row, which carries its subject and opens on it
## (`HudAttentionVocab.ATTENTION_PANEL_SUBJECT`). This was the only one while a row carried a KIND and
## no band: its `Open ▸` could then bring back nothing but the band the card was already on, so with
## two windows open one of them was unreachable once dismissed. It stays because it is the way in for
## a player who never opens the popover.
##
## It draws nothing at all for a single window, which is every ordinary turn: a lone tab naming the
## only band there is would be a row of chrome saying what the title already says.
func _build_band_tabs() -> void:
	var bands: Array = _payload.get(PAYLOAD_BANDS, [])
	if bands.size() < BAND_TABS_MIN_ROWS:
		return
	var row := _wrapping_row(HudLoadoutVocab.BAND_TAB_SEPARATION)
	for band_variant in bands:
		if not (band_variant is Dictionary):
			continue
		var band: Dictionary = band_variant
		var band_id := int(band.get("band_id", 0))
		var label := String(band.get("label", ""))
		var tab := Button.new()
		tab.text = label
		tab.tooltip_text = HudLoadoutVocab.BAND_TAB_TOOLTIP_FORMAT % label
		tab.focus_mode = Control.FOCUS_NONE
		# **THE ID AS TEXT, like every other row meta on this card.** A harness reads a row's meta back
		# as a string, and `String(<int>)` is not a constructor GDScript offers — it RAISES, which
		# aborts the walk rather than failing a claim.
		tab.set_meta(HudLoadoutVocab.BAND_TAB_META, str(band_id))
		tab.add_theme_font_size_override("font_size", HudLoadoutVocab.BAND_TAB_FONT_SIZE)
		# The subject wears the PRIMARY treatment and the others the ghost, the same "you are here"
		# vocabulary every picker in this HUD uses. A `disabled` subject would read as unavailable.
		HudStyle.apply_button(tab, "primary" if bool(band.get("subject", false)) else "ghost")
		tab.pressed.connect(func() -> void: band_selected.emit(band_id))
		row.add_child(tab)
	_header.add_child(row)

# ---- the three columns ------------------------------------------------------

## COLUMN 1 — the kits. **It opens on the kits the band ALREADY HOLDS** (`loadout_window.kits`), the
## default outfit the sim applied when it made the band. **Draw the counts as-is** — the sim fitted
## that spread to the band's carry when it applied it, and a second clamp here would disagree with
## the first.
func _build_kits_column(payload: Dictionary) -> Control:
	var rows: Array = payload.get(PAYLOAD_KITS, [])
	var held := 0
	for row_variant in rows:
		if row_variant is Dictionary:
			held += int((row_variant as Dictionary).get("count", 0))
	var outfit: Dictionary = payload.get(PAYLOAD_OUTFIT, {})
	var col := _column(HudLoadoutVocab.KITS_HEAD, HudLoadoutVocab.KITS_NOTE,
		HudLoadoutVocab.KITS_COLUMN_WIDTH, _count_text(held, HudLoadoutVocab.KITS_TOTAL_ONE,
			HudLoadoutVocab.KITS_TOTAL_MANY), _outfit_button(outfit) if not rows.is_empty() else null)
	if rows.is_empty():
		col.add_child(_caption(HudLoadoutVocab.EMPTY_NOTICE, HudStyle.INK_FAINT,
			HudLoadoutVocab.ROW_NOTE_FONT_SIZE, true))
		return col
	var is_take := bool(payload.get(PAYLOAD_IS_TAKE, false)) and not _parent_name().is_empty()
	if is_take:
		col.add_child(_take_legend(String(payload.get(PAYLOAD_SUBJECT_NAME, ""))))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", HudLoadoutVocab.KIT_ROW_PADDING)
	for row_variant in rows:
		if row_variant is Dictionary:
			list.add_child(_kit_row(row_variant as Dictionary, is_take))
	col.add_child(list)
	return col

## `1 kit` / `7 kits`, the count beside a column's head.
func _count_text(count: int, one: String, many: String) -> String:
	return one if count == 1 else many % count

## The "Outfit for my work" button, right-aligned in the kits column's head row. Disabled (the tooltip
## says why) rather than hidden, so the card keeps one shape.
func _outfit_button(outfit: Dictionary) -> Control:
	if outfit.is_empty():
		return null
	var button := Button.new()
	button.text = HudLoadoutVocab.OUTFIT_LABEL
	button.tooltip_text = String(outfit.get(OUTFIT_TOOLTIP, ""))
	button.disabled = not bool(outfit.get(OUTFIT_ENABLED, false))
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta(HudLoadoutVocab.OUTFIT_BUTTON_META, true)
	button.add_theme_font_size_override("font_size", HudLoadoutVocab.ROW_NOTE_FONT_SIZE)
	HudStyle.apply_button(button, "ghost")
	button.pressed.connect(func() -> void: outfit_requested.emit())
	return button

## The key above a take's kit rows: light is what the splinter takes, dark what the home band keeps.
func _take_legend(subject_name: String) -> Control:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", HudLoadoutVocab.TAKE_LEGEND_SEPARATION)
	flow.set_meta(HudLoadoutVocab.TAKE_LEGEND_META, true)
	var indent := Control.new()
	indent.custom_minimum_size = Vector2(HudLoadoutVocab.KIT_BAR_INDENT, 0.0)
	flow.add_child(indent)
	flow.add_child(_legend_entry(HudStyle.INK_DIM, HudLoadoutVocab.TAKE_LEGEND_BAR_SIZE,
		HudLoadoutVocab.TAKE_LEGEND_TAKES_FORMAT % subject_name))
	flow.add_child(_legend_entry(HudStyle.LINE, HudLoadoutVocab.TAKE_LEGEND_BAR_SIZE,
		HudLoadoutVocab.TAKE_LEGEND_KEEPS_FORMAT % _parent_name()))
	return flow

func _legend_entry(color: Color, size: Vector2, text: String) -> Control:
	var entry := HBoxContainer.new()
	entry.add_theme_constant_override("separation", HudLoadoutVocab.SWATCH_SEPARATION)
	var swatch := ColorRect.new()
	swatch.color = color
	swatch.custom_minimum_size = size
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	entry.add_child(swatch)
	entry.add_child(_caption(text, HudStyle.INK_FAINT, HudLoadoutVocab.TAKE_LEGEND_FONT_SIZE))
	return entry

## **THE ROW CARRIES ITS OWN `can_add`** — see `PAYLOAD_KITS`. Reading it off the meter was right
## while every row shared one count budget; kits weigh what they expand to now, and a take caps them
## per item. A take adds the home band's holding of the kit under the row (`_hold_bar`).
func _kit_row(row: Dictionary, is_take: bool) -> Control:
	var kit_id := String(row.get("id", ""))
	var count := int(row.get("count", 0))
	var can_add := bool(row.get("can_add", false))
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudLoadoutVocab.ROW_BAR_SEPARATION)
	block.set_meta(HudLoadoutVocab.KIT_ROW_META, kit_id)
	var none_home := is_take and int(row.get("parent_total", 0)) <= 0
	# A kit the home band holds none of is dimmed whole, never hidden: it is a fact about the parent.
	if none_home:
		block.modulate.a = HudLoadoutVocab.NONE_HOME_ALPHA

	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudLoadoutVocab.ROW_SEPARATION)
	# The kit's own mark where it has one (`KIT_MARKS`; `for_mark_optional`, since `roadbuilding` and
	# `travois` are knowledge art outside `for_mark`'s table), else its job's art through the table the
	# compose sheet's kit picker reads, else the generic satchel.
	var mark := HudSprites.for_mark_optional(String(HudLoadoutVocab.KIT_MARKS.get(kit_id, "")))
	if mark == null:
		mark = HudSprites.for_mark(String(HudComposeVocab.KIT_JOB_MARKS.get(
			String(row.get("job", "")), HudComposeVocab.KIT_JOB_MARK_FALLBACK)))
	var icon := HudWidgets.build_marker_icon(mark, "", HudLoadoutVocab.KIT_ICON_SIZE,
		HudLoadoutVocab.ROW_FONT_SIZE)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if count <= 0:
		icon.modulate.a = HudLoadoutVocab.KIT_ICON_IDLE_ALPHA
	line.add_child(icon)

	var face := VBoxContainer.new()
	face.add_theme_constant_override("separation", HudLoadoutVocab.KIT_FACE_SEPARATION)
	face.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	face.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var name_label := Label.new()
	name_label.text = String(row.get("display_name", kit_id))
	name_label.add_theme_font_size_override("font_size", HudLoadoutVocab.KIT_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color",
		HudStyle.INK if count > 0 else HudStyle.INK_DIM)
	face.add_child(name_label)
	var sub_text := HudLoadoutVocab.KIT_JOBS_SEPARATOR.join(PackedStringArray([
		String(row.get("jobs_text", "")), String(row.get("uses_text", ""))]))
	var sub := _caption(sub_text, HudStyle.INK_FAINT, HudLoadoutVocab.KIT_SUB_FONT_SIZE)
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub.clip_text = true
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	HudWidgets.set_label_tooltip(sub, sub_text)
	face.add_child(sub)
	line.add_child(face)

	# The work's want, beside the stepper and only for a kit it wants: amber while the pick is under it.
	var want := int(row.get("want", 0))
	if want > 0:
		var ink := HudStyle.WARN if count < want else HudStyle.INK_FAINT
		var pill := PanelContainer.new()
		pill.add_theme_stylebox_override("panel", HudStyle.chip_stylebox(ink))
		pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var want_line := _caption(HudLoadoutVocab.WORK_WANT_FORMAT % want, ink,
			HudLoadoutVocab.ROW_NOTE_FONT_SIZE)
		want_line.set_meta(HudLoadoutVocab.WORK_WANT_META, true)
		pill.add_child(want_line)
		line.add_child(pill)
	var count_label := _add_stepper(line, count, can_add,
		func(next: int) -> void: kit_count_changed.emit(kit_id, next),
		String(row.get("add_tip", "")))
	block.add_child(line)

	if is_take:
		if none_home:
			var none := _caption(HudLoadoutVocab.HOLDS_NONE_FORMAT % _parent_name(),
				HudStyle.INK_FAINT, HudLoadoutVocab.HOLD_KEEPS_FONT_SIZE)
			none.set_meta(HudLoadoutVocab.NONE_HOME_META, kit_id)
			block.add_child(_indented(none, HudLoadoutVocab.KIT_BAR_INDENT))
		else:
			var total := int(row.get("parent_total", 0))
			block.add_child(_hold_bar(kit_id, count, total, HudStyle.INK_DIM,
				String(row.get("bar_tip", "")),
				HudLoadoutVocab.KEEPS_FORMAT % int(row.get("parent_keeps", 0)),
				HudLoadoutVocab.HOLD_KEEPS_WIDTH, HudLoadoutVocab.KIT_BAR_INDENT,
				int(row.get("max_take", LoadoutHoldBar.NOT_DRAGGABLE)), count_label,
				func(next: int) -> void: kit_count_changed.emit(kit_id, next)))
	return block

## One take bar and its `keeps` text, indented under the row's name. `taken_color` is the light part.
func _hold_bar(id: String, taken: int, total: int, taken_color: Color, tip: String,
		keeps_text: String, keeps_width: float, indent: int,
		max_take: int = LoadoutHoldBar.NOT_DRAGGABLE, count_label: Label = null,
		on_commit: Callable = Callable()) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudLoadoutVocab.HOLD_BAR_SEPARATION)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(indent, 0.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)
	var bar := LoadoutHoldBar.new()
	bar.configure(float(taken), float(total), taken_color, HudStyle.LINE, max_take)
	bar.tooltip_text = tip
	if bar.draggable():
		bar.tooltip_text = "%s\n%s" % [tip, HudLoadoutVocab.BAR_TIP_DRAG]
		# The row's count follows the drag live; the order goes once, on release.
		if count_label != null:
			bar.take_previewed.connect(func(value: int) -> void: count_label.text = str(value))
		if on_commit.is_valid():
			bar.take_committed.connect(on_commit)
	bar.set_meta(HudLoadoutVocab.HOLD_BAR_META, id)
	row.add_child(bar)
	var keeps := _caption(keeps_text, HudStyle.INK_FAINT, HudLoadoutVocab.HOLD_KEEPS_FONT_SIZE)
	keeps.custom_minimum_size = Vector2(keeps_width, 0.0)
	keeps.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	keeps.set_meta(HudLoadoutVocab.KEEPS_LINE_META, id)
	row.add_child(keeps)
	return row

func _indented(content: Control, indent: int) -> Control:
	var row := HBoxContainer.new()
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(indent, 0.0)
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(spacer)
	row.add_child(content)
	return row

## COLUMN 2 — the resources. **It opens on the pile the band already holds**, not on zero: the sim
## applied the profile's starting pile when it made the band, so a player who touches nothing still
## walks out with something to build from.
func _build_materials_column(payload: Dictionary) -> Control:
	var rows: Array = payload.get(PAYLOAD_MATERIALS, [])
	var held := 0
	for row_variant in rows:
		if row_variant is Dictionary:
			held += int((row_variant as Dictionary).get("units", 0))
	var col := _column(HudLoadoutVocab.RESOURCES_HEAD, HudLoadoutVocab.RESOURCES_NOTE,
		HudLoadoutVocab.MATERIALS_COLUMN_WIDTH, _count_text(held,
			HudLoadoutVocab.RESOURCES_TOTAL_ONE, HudLoadoutVocab.RESOURCES_TOTAL_MANY))
	if rows.is_empty():
		col.add_child(_caption(HudLoadoutVocab.EMPTY_NOTICE, HudStyle.INK_FAINT,
			HudLoadoutVocab.ROW_NOTE_FONT_SIZE, true))
		return col
	var is_take := bool(payload.get(PAYLOAD_IS_TAKE, false)) and not _parent_name().is_empty()
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", HudLoadoutVocab.KIT_ROW_PADDING)
	for row_variant in rows:
		if row_variant is Dictionary:
			list.add_child(_material_row(row_variant as Dictionary, is_take))
	col.add_child(list)
	return col

func _material_row(row: Dictionary, is_take: bool) -> Control:
	var material_id := String(row.get("id", ""))
	var units := int(row.get("units", 0))
	var can_add := bool(row.get("can_add", false))
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudLoadoutVocab.ROW_BAR_SEPARATION)
	block.set_meta(HudLoadoutVocab.MATERIAL_ROW_META, material_id)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudLoadoutVocab.SWATCH_SEPARATION)
	var swatch := _swatch(row.get("color", HudStyle.INK_FAINT))
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.add_child(swatch)
	# The name alone.
	var face := VBoxContainer.new()
	face.add_theme_constant_override("separation", HudLoadoutVocab.KIT_FACE_SEPARATION)
	face.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	face.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var name_label := Label.new()
	name_label.text = String(row.get("label", material_id))
	name_label.add_theme_font_size_override("font_size", HudLoadoutVocab.KIT_NAME_FONT_SIZE)
	name_label.add_theme_color_override("font_color",
		HudStyle.INK if units > 0 else HudStyle.INK_DIM)
	face.add_child(name_label)
	line.add_child(face)
	var units_label := _add_stepper(line, units, can_add,
		func(next: int) -> void: material_units_changed.emit(material_id, next),
		String(row.get("add_tip", "")))
	block.add_child(line)
	if is_take:
		var color: Color = row.get("color", HudStyle.INK_FAINT)
		block.add_child(_hold_bar(material_id, units, int(row.get("parent_total", 0)),
			color, String(row.get("bar_tip", "")),
			HudLoadoutVocab.KEEPS_FORMAT % int(row.get("parent_keeps", 0)),
			HudLoadoutVocab.MATERIAL_KEEPS_WIDTH, HudLoadoutVocab.MATERIAL_BAR_INDENT,
			int(row.get("max_take", LoadoutHoldBar.NOT_DRAGGABLE)), units_label,
			func(next: int) -> void: material_units_changed.emit(material_id, next)))
	return block

## COLUMN 3 — what the pile builds. The legend rides ABOVE the list because it is the key for the
## swatches on every row below it, and it names EVERY pickable material in the resources column's own
## order — including the ones nothing on the list is made of, which is itself a reading.
func _build_recipes_column(payload: Dictionary) -> Control:
	var col := _column(HudLoadoutVocab.BUILDS_HEAD, HudLoadoutVocab.BUILDS_NOTE,
		HudLoadoutVocab.BUILDS_COLUMN_MIN_WIDTH)
	col.add_child(_legend(payload.get(PAYLOAD_MATERIALS, [])))
	var rows: Array = payload.get(PAYLOAD_RECIPES, [])
	if rows.is_empty():
		col.add_child(_caption(HudLoadoutVocab.EMPTY_NOTICE, HudStyle.INK_FAINT,
			HudLoadoutVocab.ROW_NOTE_FONT_SIZE, true))
		return col
	for row_variant in rows:
		if row_variant is Dictionary:
			col.add_child(_recipe_row(row_variant as Dictionary))
			col.add_child(_rule(HudStyle.LINE_SOFT))
	return col

func _legend(materials: Array) -> Control:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudLoadoutVocab.BUDGET_ROW_SEPARATION)
	block.add_child(_caption(HudLoadoutVocab.LEGEND_HEAD.to_upper(), HudStyle.INK_FAINT,
		HudLoadoutVocab.LEGEND_FONT_SIZE))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", HudLoadoutVocab.LEGEND_SEPARATION)
	for material_variant in materials:
		if not (material_variant is Dictionary):
			continue
		var material: Dictionary = material_variant
		var entry := HBoxContainer.new()
		entry.add_theme_constant_override("separation", HudLoadoutVocab.SWATCH_SEPARATION)
		entry.set_meta(HudLoadoutVocab.LEGEND_ENTRY_META, String(material.get("id", "")))
		entry.add_child(_swatch(material.get("color", HudStyle.INK_FAINT)))
		entry.add_child(_caption(String(material.get("label", "")), HudStyle.INK_DIM,
			HudLoadoutVocab.LEGEND_FONT_SIZE))
		flow.add_child(entry)
	block.add_child(flow)
	return block

func _recipe_row(row: Dictionary) -> Control:
	var count := int(row.get("count", 0))
	var reachable := count > 0
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 0)
	block.set_meta(HudLoadoutVocab.RECIPE_ROW_META, String(row.get("id", "")))
	# **DIMMED, NEVER HIDDEN.** A recipe the pile cannot reach is the column's most useful row: it is
	# what tells a player they are one unit of hide short of a tunic.
	block.modulate.a = 1.0 if reachable else HudLoadoutVocab.UNREACHABLE_ALPHA

	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", HudLoadoutVocab.ROW_SEPARATION)
	var name_label := Label.new()
	name_label.text = String(row.get("display_name", ""))
	name_label.add_theme_font_size_override("font_size", HudLoadoutVocab.ROW_FONT_SIZE)
	name_label.add_theme_color_override("font_color",
		HudStyle.INK if reachable else HudStyle.INK_DIM)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(name_label)
	var count_label := Label.new()
	count_label.text = (HudLoadoutVocab.RECIPE_COUNT_FORMAT % count) if reachable \
		else HudLoadoutVocab.RECIPE_COUNT_NONE
	count_label.set_meta(HudLoadoutVocab.RECIPE_COUNT_META, count)
	count_label.add_theme_font_size_override("font_size", HudLoadoutVocab.RECIPE_COUNT_FONT_SIZE)
	count_label.add_theme_color_override("font_color",
		HudStyle.SIGNAL if reachable else HudStyle.INK_FAINT)
	line.add_child(count_label)
	block.add_child(line)

	var cost := HFlowContainer.new()
	cost.add_theme_constant_override("h_separation", HudLoadoutVocab.LEGEND_SEPARATION)
	for input_variant in row.get("inputs", []):
		if not (input_variant is Dictionary):
			continue
		var input: Dictionary = input_variant
		var pair := HBoxContainer.new()
		pair.add_theme_constant_override("separation", HudLoadoutVocab.SWATCH_SEPARATION)
		pair.add_child(_swatch(input.get("color", HudStyle.INK_FAINT)))
		pair.add_child(_caption(HudLoadoutVocab.RECIPE_INPUT_AMOUNT_FORMAT
			% HudLoadoutVocab.amount_text(float(input.get("amount", 0.0))),
			HudStyle.INK_DIM, HudLoadoutVocab.ROW_NOTE_FONT_SIZE))
		cost.add_child(pair)
	# The work value rides with the costs: a recipe's price is its materials AND the hands it takes.
	cost.add_child(_caption(HudLoadoutVocab.RECIPE_WORK_FORMAT
		% HudLoadoutVocab.amount_text(float(row.get("work", 0.0))),
		HudStyle.INK_FAINT, HudLoadoutVocab.ROW_NOTE_FONT_SIZE))
	block.add_child(cost)
	return block

# ---- footer -----------------------------------------------------------------

## ⛔ **THE FOOTER CONTROL CLOSES THE CARD. IT SENDS NOTHING, AND ITS FACE MUST NOT READ AS ONE.**
## Every stepper press already sends the whole allocation, so there is no order left for a button to
## carry — and a button that still said `Set out` would promise the one thing this card no longer
## defers. It is the ✕'s twin in a shape the eye finds (`HudLoadoutVocab.CLOSE_LABEL`), and it emits
## the same `dismissed`: nothing is lost by pressing it, and nothing is lost by not.
func _build_footer() -> void:
	# **THE LEADING END OF A ROW THE CARD IS ALREADY SPENDING.** It adds no row and moves no height —
	# the footer exists for the button, and the space to its left was empty. The note expands, which
	# holds `Set out` hard right, so the control does not move either.
	var note := _caption(HudLoadoutVocab.FOOTER_NOTE, HudStyle.INK_DIM,
		HudLoadoutVocab.SUBTITLE_FONT_SIZE, _is_narrow())
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer.add_child(note)
	var close := Button.new()
	close.text = HudLoadoutVocab.CLOSE_LABEL
	close.tooltip_text = HudLoadoutVocab.CLOSE_TOOLTIP
	close.focus_mode = Control.FOCUS_NONE
	close.set_meta(HudLoadoutVocab.CLOSE_BUTTON_META, true)
	close.add_theme_font_size_override("font_size", HudLoadoutVocab.CLOSE_FONT_SIZE)
	HudStyle.apply_button(close, "primary")
	close.pressed.connect(func() -> void: dismissed.emit())
	_footer.add_child(close)

# ---- the carry meter -------------------------------------------------------

## ⛔ **ONE METER FOR THE BAND** (#732) — the free carry as a big number, a legend of what the pack
## holds, and a stacked bar; nothing else. Printing "28 of 30 packed" beside "2 / 30 carry left" states
## one fact twice, and the bar already draws the spent part. It sits in the header because it spans
## both columns that spend it.
##
## ⛔ **THE METER NEVER WEARS WARNING INK.** A band that is not moving is never warned it is over its
## carry, so an over-full band reads `0 / C carry left` in the calm ink and its bar draws full.
func _carry_meter(carry: Dictionary, materials: Array, food: Dictionary) -> Control:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", HudLoadoutVocab.BUDGET_ROW_SEPARATION)
	block.set_meta(HudLoadoutVocab.BUDGET_METER_META, HudLoadoutVocab.BUDGET_CARRY)
	var total := float(carry.get(BUDGET_TOTAL, 0.0))
	# What is actually FREE: the whole carry less the goods AND the food in it. Floored at ZERO.
	var remaining := maxf(float(carry.get(CARRY_FREE, 0.0)), 0.0)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", HudLoadoutVocab.ROW_SEPARATION)
	var free := _caption(HudLoadoutVocab.free_room(remaining,
		float(carry.get(CARRY_LIGHTEST, 0.0))), HudStyle.INK,
		HudLoadoutVocab.FREE_FONT_SIZE)
	free.set_meta(HudLoadoutVocab.CARRY_FREE_META, true)
	top.add_child(free)
	var rest_format := HudLoadoutVocab.CARRY_REST_FORMAT if bool(_payload.get(PAYLOAD_IS_TAKE, false)) \
		else HudLoadoutVocab.START_REST_FORMAT
	var rest := _caption(rest_format % HudLoadoutVocab.whole_amount(total),
		HudStyle.INK_DIM, HudLoadoutVocab.BUDGET_FONT_SIZE)
	rest.size_flags_vertical = Control.SIZE_SHRINK_END
	rest.set_meta(HudLoadoutVocab.CARRY_REST_META, true)
	top.add_child(rest)
	var food_info := _food_text(food) if not food.is_empty() else {}
	var legend := _meter_legend(carry, materials, food_info)
	if _is_narrow():
		# The legend takes its own line under the figure, and wraps within it.
		block.add_child(top)
		block.add_child(legend)
	else:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(spacer)
		top.add_child(legend)
		block.add_child(top)

	block.add_child(_rounded_bar(_carry_bar_segments(carry, materials, remaining)))
	if bool(food_info.get("short", false)):
		var clause := _caption(HudLoadoutVocab.FOOD_ROOM_CLAUSE, HudStyle.INK_FAINT,
			HudLoadoutVocab.METER_LEGEND_FONT_SIZE)
		clause.set_meta(HudLoadoutVocab.FOOD_CLAUSE_META, true)
		block.add_child(clause)
	return block

## The legend over the bar: `Kits N · Resources N · Food X of Y`, each beside its segment's swatch.
## The food entry is omitted on a window carrying none.
func _meter_legend(carry: Dictionary, materials: Array, food_info: Dictionary) -> Control:
	var legend := _wrapping_row(HudLoadoutVocab.METER_LEGEND_SEPARATION)
	legend.size_flags_vertical = Control.SIZE_SHRINK_END
	var resources := 0.0
	var colors: Array = []
	for row_variant in materials:
		if row_variant is Dictionary:
			resources += float((row_variant as Dictionary).get("load", 0.0))
			if colors.size() < HudLoadoutVocab.METER_RESOURCES_SWATCHES:
				colors.append((row_variant as Dictionary).get("color", HudStyle.INK_FAINT))
	legend.add_child(_meter_legend_entry([HudLoadoutVocab.BUDGET_SPENT_COLOR],
		HudLoadoutVocab.METER_KITS_FORMAT % HudLoadoutVocab.whole_amount(
			float(carry.get(CARRY_KIT_LOAD, 0.0)))))
	legend.add_child(_meter_legend_entry(colors if not colors.is_empty() else [HudStyle.INK_FAINT],
		HudLoadoutVocab.METER_RESOURCES_FORMAT % HudLoadoutVocab.whole_amount(resources)))
	if not food_info.is_empty():
		var entry := _meter_legend_entry([HudLoadoutVocab.FOOD_SEGMENT_COLOR],
			String(food_info.get("text", "")))
		# The label alone carries the handle, so a harness reads the food line without the swatch.
		for child in entry.get_children():
			if child is Label:
				child.set_meta(HudLoadoutVocab.FOOD_LINE_META, true)
		legend.add_child(entry)
	return legend

func _meter_legend_entry(colors: Array, text: String) -> Control:
	var entry := HBoxContainer.new()
	entry.add_theme_constant_override("separation", HudLoadoutVocab.SWATCH_SEPARATION)
	var swatches := HBoxContainer.new()
	swatches.add_theme_constant_override("separation", 0)
	swatches.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for color in colors:
		var rect := ColorRect.new()
		rect.color = color
		rect.custom_minimum_size = Vector2(HudLoadoutVocab.SWATCH_SIZE.x / float(colors.size()),
			HudLoadoutVocab.SWATCH_SIZE.y)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatches.add_child(rect)
	entry.add_child(swatches)
	entry.add_child(_caption(text, HudStyle.INK_DIM, HudLoadoutVocab.METER_LEGEND_FONT_SIZE))
	return entry

## The segments inside a pill-shaped track, clipped to its rounded ends, with a hairline gap between
## them. The track's own ink is the remainder's.
func _rounded_bar(segments: Array) -> Control:
	var host := PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.LINE
	box.set_corner_radius_all(int(HudLoadoutVocab.BUDGET_BAR_HEIGHT * 0.5))
	host.add_theme_stylebox_override("panel", box)
	host.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	host.custom_minimum_size = Vector2(0.0, HudLoadoutVocab.BUDGET_BAR_HEIGHT)
	var bar := HudWidgets.build_composition_bar(segments)
	bar.add_theme_constant_override("separation", HudLoadoutVocab.METER_SEGMENT_GAP)
	bar.custom_minimum_size = Vector2(0.0, HudLoadoutVocab.BUDGET_BAR_HEIGHT)
	host.add_child(bar)
	return host

## The bar: the KITS as one segment (kits are interchangeable hands with nothing to tell apart, so a
## stack by kit would be a second colour vocabulary beside the material legend), then each material
## in its swatch colour — the pile in exactly the colours the third column prices it in — then the
## FOOD in its own tint, then the remainder. The segments sum to the whole carry.
##
## **A REMAINDER OF ZERO DRAWS NOTHING.** `build_composition_bar` floors every segment's stretch ratio
## at `COMPOSITION_MIN_RATIO` so a one-unit segment stays a visible sliver, which means a zero segment
## handed to it renders as a sliver of *nothing left* on a full pack — a bar that never quite fills.
func _carry_bar_segments(carry: Dictionary, materials: Array, remaining: float) -> Array:
	var segments: Array = []
	var kit_load := float(carry.get(CARRY_KIT_LOAD, 0.0))
	if kit_load > 0.0:
		segments.append({"key": HudLoadoutVocab.KITS_HEAD, "count": kit_load,
			"color": HudLoadoutVocab.BUDGET_SPENT_COLOR, "tooltip": HudLoadoutVocab.KITS_HEAD})
	for row_variant in materials:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		var row_load := float(row.get("load", 0.0))
		if row_load <= 0.0:
			continue
		segments.append({"key": String(row.get("id", "")), "count": row_load,
			"color": row.get("color", HudStyle.INK_FAINT),
			"tooltip": String(row.get("label", ""))})
	var food_load := float(carry.get(CARRY_FOOD_LOAD, 0.0))
	if food_load > HudLoadoutVocab.CARRY_EPSILON:
		segments.append({"key": HudLoadoutVocab.FOOD_SEGMENT_KEY, "count": food_load,
			"color": HudLoadoutVocab.FOOD_SEGMENT_COLOR,
			"tooltip": HudLoadoutVocab.FOOD_FIXED_FORMAT % HudLoadoutVocab.whole_amount(food_load)})
	if remaining > HudLoadoutVocab.CARRY_EPSILON:
		segments.append({"key": "", "count": remaining,
			"color": HudLoadoutVocab.BUDGET_REMAINDER_COLOR})
	return segments

# ---- small builders ---------------------------------------------------------

## A header row: a plain row across three columns, a wrapping one in the narrow arrangements.
func _wrapping_row(separation: int) -> Container:
	if not _is_narrow():
		var box := HBoxContainer.new()
		box.add_theme_constant_override("separation", separation)
		return box
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", separation)
	flow.add_theme_constant_override("v_separation", HudLoadoutVocab.BUDGET_ROW_SEPARATION)
	return flow

func _column(head_text: String, note_text: String, min_width: float, count_text: String = "",
		trailing: Control = null) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(min_width, 0.0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", HudLoadoutVocab.COLUMN_ROW_SEPARATION)
	var head_row := HBoxContainer.new()
	head_row.add_theme_constant_override("separation", HudLoadoutVocab.COLUMN_HEAD_SEPARATION)
	var head := Label.new()
	head.text = head_text.to_upper()
	head.add_theme_font_size_override("font_size", HudLoadoutVocab.COLUMN_HEAD_FONT_SIZE)
	head.add_theme_color_override("font_color", HudStyle.INK_DIM)
	head_row.add_child(head)
	if not count_text.is_empty():
		head_row.add_child(_caption(count_text, HudStyle.INK_FAINT,
			HudLoadoutVocab.COLUMN_COUNT_FONT_SIZE))
	if trailing != null:
		var fill := Control.new()
		fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head_row.add_child(fill)
		head_row.add_child(trailing)
	col.add_child(head_row)
	# **AN EMPTY NOTE DRAWS NOTHING.** A caption node holding `""` still takes a row of layout, which
	# is a blank line under one column's head and not under the other two — the ragged column the
	# builds note's deletion exists to remove.
	if not note_text.is_empty():
		col.add_child(_caption(note_text, HudStyle.INK_FAINT,
			HudLoadoutVocab.COLUMN_NOTE_FONT_SIZE, true))
	return col

## The vertical rule between two columns. **It is `HudStyle.LINE`, the same ink as the horizontal
## rules above and below the body, and NOT `hairline_stylebox()`** — a hairline is `LINE_SOFT`, which
## measured within a few values of the card's own `PANEL_SOLID` and vanished entirely at this HUD's
## fractional canvas scale. A seam nobody can see is not a quieter seam; it is no seam.
func _column_seam() -> Control:
	var seam := Panel.new()
	seam.custom_minimum_size = Vector2(HudLoadoutVocab.COLUMN_SEAM_THICKNESS, 0.0)
	var box := StyleBoxFlat.new()
	box.bg_color = HudStyle.LINE
	seam.add_theme_stylebox_override("panel", box)
	seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return seam

func _swatch(color: Variant) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color if color is Color else HudStyle.INK_FAINT
	rect.custom_minimum_size = HudLoadoutVocab.SWATCH_SIZE
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect

## The `− n +` control, in this panel's own compact metric. `HudWidgets.add_stepper_controls` is the
## one stepper primitive in the HUD; a hand-rolled pair of buttons here would be a second one.
func _add_stepper(row: HBoxContainer, count: int, plus_enabled: bool, on_change: Callable,
		plus_blocked_reason: String = "") -> Label:
	return HudWidgets.add_stepper_controls(row, count, plus_enabled, on_change, true, {
		HudWidgets.STEPPER_METRIC_BUTTON_WIDTH: HudLoadoutVocab.STEPPER_BUTTON_WIDTH,
		HudWidgets.STEPPER_METRIC_VALUE_WIDTH: HudLoadoutVocab.STEPPER_VALUE_WIDTH,
		HudWidgets.STEPPER_METRIC_PADDING_H: HudLoadoutVocab.STEPPER_PADDING_H,
	}, plus_blocked_reason)

func _caption(text: String, ink: Color, font_size: int, wrap: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _rule(color: Color) -> Control:
	var rule := Panel.new()
	rule.custom_minimum_size = Vector2(0.0, HudLoadoutVocab.RULE_THICKNESS)
	var box := StyleBoxFlat.new()
	box.bg_color = color
	rule.add_theme_stylebox_override("panel", box)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rule

func _wrap_padded(content: Control, padding_h: int, padding_v: int) -> MarginContainer:
	var host := MarginContainer.new()
	host.add_theme_constant_override("margin_left", padding_h)
	host.add_theme_constant_override("margin_right", padding_h)
	host.add_theme_constant_override("margin_top", padding_v)
	host.add_theme_constant_override("margin_bottom", padding_v)
	host.add_child(content)
	return host

# ---- geometry ---------------------------------------------------------------

## The room the card may use — the viewport MINUS every reserved edge strip and every overlay, which
## the controller hands over as `room_bounds`. A card measured against the whole window grows under a
## docked panel's strip and under the event bar.
func _room() -> Rect2:
	return available_room(HudLoadoutVocab.VIEWPORT_MARGIN)

## The card centres in the room; the reopen pill sits at the TOP of it, where it cannot be mistaken
## for a control belonging to whatever the player dismissed the card to look at.
func _place() -> void:
	var room := _room()
	var x := room.position.x + maxf((room.size.x - size.x) * 0.5, 0.0)
	if _card != null and _card.visible:
		position = Vector2(x, room.position.y + maxf((room.size.y - size.y) * 0.5, 0.0))
		return
	position = Vector2(x, room.position.y + HudLoadoutVocab.REOPEN_PADDING)

## Everything in the card that is NOT inside the scroll: the header block, the footer block and the
## two hairlines between them.
func _chrome_height() -> float:
	var height := HudLoadoutVocab.RULE_THICKNESS * 2.0
	if _header != null and _header.get_parent() is Control:
		height += (_header.get_parent() as Control).get_combined_minimum_size().y
	if _footer != null and _footer.get_parent() is Control:
		height += (_footer.get_parent() as Control).get_combined_minimum_size().y
	return height

## The room the vertical scrollbar needs, whether or not it is currently shown. Reserved
## unconditionally: the ceiling here is the ROOM, so a taller or shorter window turns the internal
## scrollbar on and off, and a gutter reserved only while scrolling would jump the card's width.
func _scroll_gutter() -> float:
	if _scroll == null:
		return 0.0
	return _scroll.get_v_scroll_bar().get_combined_minimum_size().x
