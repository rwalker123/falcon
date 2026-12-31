extends Control
class_name ComposeSheet

## The COMPOSE SHEET — the write state of the selection card (docs/plan_tile_panel_layout.md §10-§15).
##
## WHY IT EXISTS. Part 1 bounded the selection card by capping its drawer; it did not make the
## drawer SMALL. The two compose blocks (`%ForageAssignControls` / `%HerdAssignControls`) are ~270px
## of always-expanded picker living permanently in a column that also has to show the land, the
## roster and the detail rows. Composing is MODAL BY NATURE — you open it, decide, commit, done — so
## the read state keeps the column and the write state borrows space only while in use.
##
## THREE STRUCTURAL RULES, each of which this repo has already got wrong once:
##
## 1. THE CARD IS AN `AutoSizingPanel`, NOT A `DockScrollFit` CARD. The root CLAUDE.md rule: a
##    FREE-FLOATING panel measured against the VIEWPORT is `AutoSizingPanel.fit_to_content`;
##    `DockScrollFit` is for a card inside a dock's `VBoxContainer`, whose size the container
##    overwrites every layout pass and whose ceiling is the DOCK's remaining height. This sheet
##    floats, so it is the AutoSizingPanel case — the opposite of what Part 1's drawer needed.
##    Picking the wrong one misbehaves SILENTLY rather than failing.
##
## 2. THE CATCHER IS NESTED, NOT SIBLINGED. This node IS the full-screen dismiss catcher
##    (`MOUSE_FILTER_STOP`), with the card as its CHILD — reusing `NarrativeForkPanel` exactly. As
##    siblings the ordering is ambiguous and the catcher swallows the card's own clicks. And the
##    catcher is pinned to the viewport EXPLICITLY (`_sync_to_viewport`): the node is hidden until a
##    compose opens, and a hidden Control's full-rect anchors do not settle, leaving a zero-size rect.
##
## 3. NO SCRIM. `NarrativeForkPanel` dims because a fork is a story beat demanding attention. An
##    assignment is a working action composed AGAINST the map — the band's work-range ring and the
##    herd's position are all live context you are reading while you dial the
##    party. This is the one place the sheet deliberately departs from the fork panel.
##
## The sheet knows nothing about foraging or hunting: the caller opens it with a title and fills
## `content()` with whatever it likes (see `Hud._open_forage_compose` / `_open_herd_compose`). The
## builders are handed that container as an explicit target — the compose blocks are NEVER
## reparented into it, because reparenting silently clears `unique_name_in_owner` and breaks every
## `%Name` lookup in the owner script (`PanelCard`'s contract note).

## Emitted whenever an open sheet closes, for any reason (✕, catcher click, Esc, or the caller's
## own `close()` on commit / selection change). The caller drops its compose state here so the two
## can never disagree about whether a sheet is open.
signal closed

## The card's NOMINAL width — what it reads at when the content fits inside it, and the floor it can
## never go below. It is deliberately NOT a cap: see `refit`, where the width is fitted to the content
## exactly as the height is.
const CARD_WIDTH := 340.0
const CARD_MIN_HEIGHT := 120.0
## THERE IS DELIBERATELY NO `CARD_MAX_HEIGHT` — see `refit`, which declares the ceiling per fit.
## Clearance kept between the card and the viewport edges (top/bottom margin, and the gap between
## the anchor card and this sheet).
const VIEWPORT_MARGIN := 16.0
const ANCHOR_GAP := 12.0
## Extra room beyond the measured content height, so the last control never sits on the border.
const CARD_EXTRA_PADDING := 12.0
const BODY_SEPARATION := 6
## Clearance, per side, between the scroll's clip edge and the body's rows. The window stretches the
## 1920x1080 base by a FRACTIONAL factor (0.972 on a 3840x1050 window), so a clip edge lands between
## device pixels and the scissor snaps it, halving the last pixel column: a row's 1px right border sat
## exactly on that column and read as missing. Rows kept this far inside the clip are never touched by
## the snap. Applied to BOTH sides so the left and right gaps stay equal.
const BODY_CLIP_INSET := 2
const HEADER_SEPARATION := 8
const CLOSE_GLYPH := "✕"
const CLOSE_TOOLTIP := "Close (Esc)"
## Matches `PanelCard`'s header: an 11pt cyan eyebrow before the 14pt subject title.
const TITLE_FONT_SIZE := 14
const EYEBROW_FONT_SIZE := 11
const CLOSE_BUTTON_WIDTH := 26.0
const HEADER_FORMAT := "[color=#%s][font_size=%d]%s[/font_size][/color]  %s"
## The mouse buttons a click-outside DISMISS accepts. Deliberately an allowlist of real clicks rather
## than a list of wheel indices to exclude — see `_on_catcher_input`.
const DISMISS_BUTTONS: Array[int] = [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]

var _card: AutoSizingPanel = null
## The `PanelContainer` that DRAWS the card. It is a real `Container` inside a plain `Control`, so it
## reports a true minimum and grows out of the card whenever the card is fitted too short — silently,
## since a Control does not clip. That is what makes it the honest thing to measure a fit against
## (`ui_preview._assert_compose_sheet_card_holds_its_content`), rather than re-deriving the same
## chrome expression `refit` already computes.
var _panel: PanelContainer = null
var _header: RichTextLabel = null
## The header ROW (title + ✕), kept because it sits OUTSIDE the scrolled body and therefore has to be
## measured beside it: a long subject name is content the card must be wide enough for too.
var _header_row: HBoxContainer = null
var _body: VBoxContainer = null
var _scroll: ScrollContainer = null
## The global rect of the card that summoned this sheet; the sheet opens BESIDE it (see `_place_card`).
var _anchor_rect: Rect2 = Rect2()
## The anchor is a box to stand above: the sheet's foot `ANCHOR_GAP` over its foot, its left edge on the
## box's, its height held inside it.
var _above := false
## Identifies the subject being composed, so the owner can tell "the same source, refreshed" from
## "a different source" on a per-snapshot re-render. Opaque to this node.
var _subject_key: String = ""
## A fit is in flight — see `refit`, which COALESCES on this rather than discarding.
var _fit_pending: bool = false
## …and a fit was asked for WHILE one was in flight, to be re-run once the in-flight one lands.
##
## ⛔ **A COALESCING GUARD MUST DEFER, NOT DISCARD, and this flag is the difference.** `refit` used to
## `return` on `_fit_pending`, throwing the request away and leaving the card fitted to content that
## had already been replaced. It is reachable in the game rather than only in a harness —
## `DrawerComposeController.refresh_compose_sheet` refits on every snapshot, so a snapshot landing in
## the same frame as an `open()` had its fit swallowed — and it is invisible to the checks that exist,
## because it self-heals on the NEXT snapshot and a card fitted too TALL still holds its content, so
## `_assert_compose_sheet_card_holds_its_content` passes either way.
##
## The author had already reasoned about swallowing on the SECOND await ("`_fit_pending` is already
## false here, so a refit arriving during this wait is not swallowed", below) and simply did not close
## the first window.
##
## **ONE COALESCED RE-RUN, NOT A QUEUE.** The flag records THAT a fit was wanted, never how many, so a
## burst collapses to a single extra pass; and it is cleared at the START of the run that honours it,
## so a request arriving during that re-run is recorded afresh rather than lost in turn.
##
## **WHAT IT IS NOT.** It is not what made `ui_preview`'s `forage_take_default` render its card taller
## than its content: that state opens the sheet twice in one frame, but both opens land BEFORE the
## first fit resumes from its await, so the one fit that runs already measures the final body. Before
## and after this flag that frame measures identically (card 766, content 683, chrome 83). The gap
## there is in `refit`'s own `chrome` term, which over-counts — see the note on `chrome` in `refit`.
var _fit_requested: bool = false
## Whether the press half of a dismiss gesture landed on the CATCHER. A dismiss needs both halves
## outside the card — see `_on_catcher_input`.
var _press_landed_outside: bool = false

func _ready() -> void:
	# The catcher: full-screen, STOP, so a click anywhere outside the card dismisses. No scrim —
	# see rule 3 above. Deliberately NOT `PRESET_FULL_RECT`: the preset's non-equal opposite anchors
	# make the engine overwrite any size we set (it warns as much), and since the node is hidden
	# until a compose opens its layout never settles anyway — `_sync_to_viewport` is the pin, so the
	# anchors stay top-left and the explicit size is authoritative.
	mouse_filter = Control.MOUSE_FILTER_STOP
	gui_input.connect(_on_catcher_input)
	resized.connect(_place_card)
	visible = false

	_card = AutoSizingPanel.new()
	_card.name = "ComposeCard"
	_card.target_width = CARD_WIDTH
	_card.min_height = CARD_MIN_HEIGHT
	# `max_height` is declared per fit, from the live viewport — see `refit`.
	_card.bottom_margin = VIEWPORT_MARGIN
	add_child(_card)

	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
	_card.add_child(_panel)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HEADER_SEPARATION)
	_panel.add_child(column)

	_header_row = _build_header_row()
	column.add_child(_header_row)

	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# The ScrollContainer insets its content by its `panel` stylebox but clips at its own full rect —
	# an empty box with side margins is exactly the clearance `BODY_CLIP_INSET` names.
	var clip_clearance := StyleBoxEmpty.new()
	clip_clearance.content_margin_left = BODY_CLIP_INSET
	clip_clearance.content_margin_right = BODY_CLIP_INSET
	_scroll.add_theme_stylebox_override("panel", clip_clearance)
	column.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.name = "ComposeBody"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", BODY_SEPARATION)
	_scroll.add_child(_body)
	# The caller rebuilds the body on every stepper tick / policy click; refit from the content
	# itself rather than asking every builder to remember to call us.
	_body.minimum_size_changed.connect(refit)

func _build_header_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HEADER_SEPARATION)
	_header = RichTextLabel.new()
	_header.bbcode_enabled = true
	_header.fit_content = true
	_header.scroll_active = false
	_header.autowrap_mode = TextServer.AUTOWRAP_OFF
	_header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_theme_font_size_override("normal_font_size", TITLE_FONT_SIZE)
	_header.add_theme_color_override("default_color", HudStyle.INK)
	row.add_child(_header)
	var close_btn := Button.new()
	close_btn.text = CLOSE_GLYPH
	close_btn.tooltip_text = CLOSE_TOOLTIP
	close_btn.custom_minimum_size = Vector2(CLOSE_BUTTON_WIDTH, 0)
	HudStyle.apply_button(close_btn, "ghost")
	close_btn.pressed.connect(close)
	row.add_child(close_btn)
	return row

# ---- public API ------------------------------------------------------------

## Open (or re-title) the sheet for `subject_key`, headed `<EYEBROW>  <title>`, floating beside
## `anchor` (the global rect of the card that summoned it). Returns the container the caller fills;
## the caller owns the content and is expected to clear + rebuild it.
func open(eyebrow: String, title: String, subject_key: String, anchor: Rect2,
		above: bool = false) -> VBoxContainer:
	_subject_key = subject_key
	_anchor_rect = anchor
	_above = above
	set_header(eyebrow, title)
	visible = true
	_sync_to_viewport()
	refit()
	return _body

## The container the caller's builders render into. Never reparent authored `%Name` nodes here —
## pass this as an explicit build target instead (see the class docs).
func content() -> VBoxContainer:
	return _body

func set_header(eyebrow: String, title: String) -> void:
	if _header == null:
		return
	_header.text = HEADER_FORMAT % [HudStyle.SIGNAL_HEX, EYEBROW_FONT_SIZE, eyebrow.to_upper(), title]

func subject_key() -> String:
	return _subject_key

func is_open() -> bool:
	return visible

func close() -> void:
	if not visible:
		return
	visible = false
	_subject_key = ""
	# A half-finished dismiss gesture must not survive the sheet it was aimed at: without this, a
	# press on the catcher followed by an Esc or a `✕` would leave the latch armed for the NEXT sheet,
	# whose first release outside would then close it with no press of its own.
	_press_landed_outside = false
	for child in _body.get_children():
		child.queue_free()
	emit_signal("closed")

## Re-fit the card to its content and re-place it. Coalesced across one frame: the content height is
## a function of the card's width, so a measurement taken in the same frame the body was rebuilt
## reports the PREVIOUS content's wrapping (the same reason `Hud._fit_subject_drawer` waits a frame).
##
## **A REQUEST ARRIVING MID-FIT IS REMEMBERED AND RE-RUN, NEVER DROPPED** — see `_fit_requested`,
## which is where that contract and the defect it closes are written down.
func refit() -> void:
	if not visible or _card == null or _body == null:
		return
	if _fit_pending:
		_fit_requested = true
		return
	_fit_pending = true
	# Cleared by the run that is about to honour it, so a request arriving DURING this pass is
	# recorded afresh rather than being swallowed by the one already being served.
	_fit_requested = false
	await get_tree().process_frame
	_fit_pending = false
	if not visible or _card == null or _body == null:
		return
	var card_style := HudStyle.card_stylebox()
	# THE HEADER'S HEIGHT IS THE ROW'S, NEVER THE LABEL'S. The row is a title `RichTextLabel` beside
	# a ✕ `Button`, and the button is the taller of the two (41 against the label's 20 at the shipped
	# faces), so measuring the label alone understated the chrome by 21px — see `_fit_width`, which
	# has always measured `_header_row` for the same reason on the other axis.
	# ⚠ **THIS TERM OVER-COUNTS, MEASURED.** On `ui_preview`'s `forage_take_default` it comes to 83
	# while the card's actual non-scroll furniture — `_card.size.y - _scroll.size.y` in the drawn
	# layout — is 27, so the card is fitted some 56px taller than its content needs and renders with
	# empty space under its commit button. The card still HOLDS its content, which is why no assertion
	# and no report has ever caught it; `_header_row.get_combined_minimum_size().y` (41) is the term
	# that does not survive contact with the laid-out header.
	var chrome := card_style.content_margin_top + card_style.content_margin_bottom \
		+ _header_row.get_combined_minimum_size().y + HEADER_SEPARATION + CARD_EXTRA_PADDING
	_sync_to_viewport()
	_fit_width(card_style)
	_place_card()
	# **A SECOND FRAME, BECAUSE THE WIDTH FIT ABOVE INVALIDATES THE HEIGHT READING BELOW IT.**
	# Godot's container sort is DEFERRED, so the body's combined minimum height read in the same pass
	# that just moved the card's width still reports the PREVIOUS width's wrapping — the same reason
	# this function waits a frame at all, one step further in. Measured: a compose sheet whose
	# improvement face grew by a few words came back 19px (one line) short, with the internal scroll
	# still DISABLED — i.e. the clamped-short-with-no-scroll state
	# `_assert_compose_sheet_card_holds_its_content` exists to catch. `_fit_pending` is already false
	# here, so a refit arriving during this wait is not swallowed.
	await get_tree().process_frame
	if not visible or _card == null or _body == null:
		return
	# THE CARD'S ONLY CEILING IS THE VIEWPORT. `fit_to_content` already clamps to `min(max_height,
	# viewport height - global_position.y - bottom_margin)`, so a FIXED pixel `max_height` can only ever
	# bite EARLIER than the real bound — and a sheet that stops growing with several hundred px of empty
	# viewport beneath it is not capped, it is clipped. A 560px constant did exactly that once the
	# COMMITTED crop block became one row per basket member instead of one line: a 4-species basket
	# (`realized_species_max` = 4, the WORST case rather than an outlier) took the body past it, and the
	# sheet scrolled internally with the `Now N` line off the top and the Forage button sliced in half.
	# Declaring it from the live viewport leaves `max_available` as the sole bound, which is what makes
	# the internal scroll mean "genuinely taller than the room below the card" — its actual purpose, and
	# still reachable on a short window. Re-read every fit because the window can be resized while a
	# sheet is open. `size.y` IS the viewport height: `_sync_to_viewport` above pins this catcher to it.
	_card.max_height = size.y
	if _above:
		_card.max_height = maxf(_anchor_rect.size.y - ANCHOR_GAP, 0.0)
		_card.position.y = _anchor_rect.position.y
	_card.fit_to_content(_body.get_combined_minimum_size().y, chrome, _scroll)
	_place_card()
	# THE DEFERRED REQUEST, honoured now that this pass has landed. Fire-and-forget, like every other
	# call site: no caller awaits `refit`, and awaiting our own re-run here would only make this
	# coroutine outlive the fit it was asked for.
	if _fit_requested:
		_fit_requested = false
		refit()

# ---- geometry --------------------------------------------------------------

## **THE CARD IS AS WIDE AS ITS WIDEST ROW, and `CARD_WIDTH` is only where that starts.** The card is
## an `AutoSizingPanel`, i.e. a plain `Control`, so no child minimum ever reaches it: pinning its rect
## to a constant does not make the content fit that constant, it just stops the CARD from admitting
## how wide the content is. What was left was a card whose own rect said 340 while the rows inside it
## demanded 384 on a local hunt (three intent presets carrying two accounts each) and 529 on a
## three-account forage patch — the `PanelContainer` that draws the card's background silently grew
## OUT of the card, and every geometry decision below (`_place_card`'s right-edge clamp and its
## off-screen fallback) was still being made against 340. The two widest rows are exactly the ones
## reported cut off in play: the 3-up preset grid and the full-width commit button.
##
## So the width is fitted from the content, like the height — the ceiling being the VIEWPORT for the
## same reason it is there (`refit` above): this card floats, and a fixed pixel cap can only ever bite
## before the real bound. **Both edges of the card are measured**: the body's rows, and the header row
## beside them, which is outside the scroll and carries the subject's name.
##
## **THE SCROLL GUTTER IS RESERVED UNCONDITIONALLY.** The sheet's ceiling is the viewport, so a taller
## window or a shorter one turns the internal scrollbar on and off — and the bar is laid over the
## body's right edge rather than narrowing it, so a gutter reserved only while scrolling would clip
## the widest rows on the frame it appears and jump the card's width on every fit. Its width is asked
## of the bar rather than named as a constant.
func _fit_width(card_style: StyleBoxFlat) -> void:
	var chrome := card_style.content_margin_left + card_style.content_margin_right
	var gutter := _scroll.get_v_scroll_bar().get_combined_minimum_size().x if _scroll != null else 0.0
	var content := maxf(_body.get_combined_minimum_size().x,
		_header_row.get_combined_minimum_size().x if _header_row != null else 0.0)
	_card.max_width = maxf(size.x - 2.0 * VIEWPORT_MARGIN, CARD_WIDTH)
	_card.fit_width(content, chrome + gutter + 2.0 * BODY_CLIP_INSET)

## Pin the catcher to the viewport EXPLICITLY rather than trusting the full-rect anchor preset: the
## node is hidden until a compose opens, and a hidden Control's layout does not settle — leaving a
## zero-size rect the card would then be positioned inside of (`NarrativeForkPanel._sync_to_viewport`).
func _sync_to_viewport() -> void:
	var rect := Rect2(Vector2.ZERO, Vector2(size))
	var viewport := get_viewport()
	if viewport != null:
		rect = viewport.get_visible_rect()
	position = Vector2.ZERO
	size = rect.size

## Float the card BESIDE the card that summoned it — the selection panel stays readable (it holds
## the subject list and the standing summary the sheet is editing), and the map stays uncovered
## where it can. Placement order: RIGHT of the anchor, else LEFT of it, else (an anchor too wide for either - a top /
## bottom dock) ABOVE or BELOW it, whichever has more room, else hugging the viewport's left margin.
func _place_card() -> void:
	if _card == null:
		return
	var bounds := Vector2(size)
	var viewport := get_viewport()
	if viewport != null:
		bounds = viewport.get_visible_rect().size
	# The card's FITTED width, never the nominal `CARD_WIDTH` — the sheet is as wide as its content
	# (see `_fit_width`), so placing it as if it were 340 would hang the widest rows off whichever
	# edge it was clamped against, which is the same lie in a different place.
	var card_width := maxf(_card.size.x, CARD_WIDTH)
	var card_height := _card.size.y
	var max_x := maxf(bounds.x - card_width - VIEWPORT_MARGIN, VIEWPORT_MARGIN)
	var max_y := maxf(bounds.y - card_height - VIEWPORT_MARGIN, VIEWPORT_MARGIN)
	var has_anchor := _anchor_rect.size != Vector2.ZERO
	var x := VIEWPORT_MARGIN
	var y := VIEWPORT_MARGIN
	if has_anchor and _above:
		x = _anchor_rect.position.x
		y = maxf(_anchor_rect.end.y - ANCHOR_GAP - card_height, _anchor_rect.position.y)
		_card.position = Vector2(clampf(x, VIEWPORT_MARGIN, max_x), y)
		return
	if has_anchor:
		y = _anchor_rect.position.y
		var right_x := _anchor_rect.end.x + ANCHOR_GAP
		var left_x := _anchor_rect.position.x - ANCHOR_GAP - card_width
		var above_room := _anchor_rect.position.y - ANCHOR_GAP - VIEWPORT_MARGIN
		var below_room := bounds.y - VIEWPORT_MARGIN - (_anchor_rect.end.y + ANCHOR_GAP)
		if right_x + card_width <= bounds.x - VIEWPORT_MARGIN:
			x = right_x
		elif left_x >= VIEWPORT_MARGIN:
			x = left_x
		elif maxf(above_room, below_room) >= card_height:
			# An anchor too wide for either side - a top / bottom dock: clear the strip vertically.
			x = _anchor_rect.position.x
			y = _anchor_rect.position.y - ANCHOR_GAP - card_height if above_room >= below_room \
				else _anchor_rect.end.y + ANCHOR_GAP
	y = clampf(y, VIEWPORT_MARGIN, max_y)
	_card.position = Vector2(clampf(x, VIEWPORT_MARGIN, max_x), y)

# ---- input -----------------------------------------------------------------

## **A DISMISS NEEDS BOTH HALVES OF THE CLICK OUTSIDE THE CARD, and that is a player-facing fix.**
##
## Only a deliberate CLICK dismisses — a wheel tick must not. This is the second place the sheet
## departs from `NarrativeForkPanel` (rule 3 above is the first), and for the same reason: a fork is
## a modal story beat, whereas an assignment is composed AGAINST a live map the player is still
## reading (docs/plan_tile_panel_layout.md §"NO SCRIM"), so scrolling over the map is an ordinary
## reading gesture and must never throw the composition away. An ALLOWLIST, not a wheel exclusion,
## so a future Godot wheel/extra button index stays non-dismissing by default.
##
## **IT DISMISSED ON THE PRESS ALONE, AND THE CARD MOVES UNDER THE POINTER.** The geometry settles
## ASYNCHRONOUSLY for at least two frames after a render — `_body.minimum_size_changed → refit →
## _place_card`, with `refit` re-arming itself — and `_place_card` has two boundary flips that move
## the card by hundreds of pixels (beside-the-anchor → hug-the-left-edge, and the height clamp). So a
## player pressing a control during that window, or on any later re-render that changes the body's
## height (a forecast reply landing, a per-snapshot refresh), pressed where the card WAS and hit the
## catcher — and the composition was silently gone. Requiring the release to land outside too is the
## standard idiom and makes a press that lands where the card was harmless.
##
## **ONE CONDITION, NO SECOND MECHANISM.** No timer, no frame-count guard, no "recently moved" flag:
## a dismiss that sometimes ignores a genuine click is worse than the bug it would paper over.
##
## The two clauses each carry a case the other cannot:
##
## * **the latch** — Godot routes a button RELEASE to whichever control took the PRESS, so a press on
##   the card never reaches this handler at all; the latch is what says the press we are releasing
##   from is the one we saw, rather than a stale event from before the sheet opened.
## * **the rect test** — that same routing means a press outside followed by a DRAG onto the card
##   delivers the release here anyway, so the release's own position is what keeps that gesture from
##   dismissing. It is measured against the card's rect merged with the `PanelContainer`'s, because
##   that panel can draw OUTSIDE the fitted card (see `_panel`) and the player is pointing at what is
##   drawn.
##
## Escape and the `✕` are unaffected — different paths, both calling `close()` directly.
func _on_catcher_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var button := event as InputEventMouseButton
	if not DISMISS_BUTTONS.has(button.button_index):
		return
	if button.pressed:
		_press_landed_outside = true
		return
	var was_outside := _press_landed_outside
	_press_landed_outside = false
	if was_outside and not _card_rect_local().has_point(button.position):
		close()

## The card as the player sees it, in this catcher's own coordinates. **Local, never global**: the
## sheet lives under a `CanvasLayer` whose transform the interface scale moves, and an event's
## `global_position` and a Control's `global_position` are not obliged to share a space under one.
## `_card` is this node's direct child and `_panel` is `_card`'s, so a plain position sum is exact.
func _card_rect_local() -> Rect2:
	if _card == null:
		return Rect2()
	var rect := Rect2(_card.position, _card.size)
	if _panel != null:
		rect = rect.merge(Rect2(_card.position + _panel.position, _panel.size))
	return rect
