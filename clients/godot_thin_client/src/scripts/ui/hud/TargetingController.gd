class_name TargetingController
extends RefCounted

## The COMMAND-TARGETING cluster (HUD decomposition, docs/plan_hud_decomposition.md): the band verbs'
## map picks — move-band (pick a destination TILE) and the verb TILE pick Scout and Trade take —
## plus the floating top-centre
## targeting banner that guides each.
##
## **THE TARGET COMES LAST (issue #529).** A verb that composes a sheet fills it in on its band's own
## drawer, and the sheet's send ARMS the pick with the sheet's values captured as a `commit` Callable. The
## valid click resolves the target and calls it, which sends the order — so the click is the commit,
## exactly as Move's click is.
##
## Built on the LegendController / TurnOrbController / SelectionCardController / DrawerComposeController /
## BandPanelController idiom: `HudLayer` holds one as `_targeting`, hands it the shared `RefCounted`
## state models BY REFERENCE, and keeps thin reflective delegators for the three methods reached BY
## NAME from outside the HUD node (`is_targeting_active` / `cancel_active_targeting` — both probed by
## Main / MapView via `has_method`, a failed probe failing SILENTLY — and `try_dispatch`, called from
## `notify_targeting_click`).
##
## IT EMITS ITS OWN SIGNALS; `HudLayer` RELAYS each onto the same-named `HudLayer` signal (the
## TurnOrbController pattern — the controller never emits a `HudLayer` signal directly):
## `targeting_changed` · `move_band_requested` · `send_expedition_requested` · `verb_pick_cancelled`.
## Reflective entry points on `HudLayer`: `notify_targeting_click` (MapView's `targeting_clicked` — a
## targeting click commits and never selects) and `notify_hex_hovered` (MapView's `tile_hovered`).
##
## Collaborators + injections:
##   • `_band_labor` — `record_pending_move` (the optimistic move overlay) and the grid pair
##     (`grid_width` / `wrap_horizontal`) the wrap-aware hex distance reads.
##   • **A REFUSED CLICK IS A HINT AT THE CURSOR, NEVER A FEED EVENT** (`show_pick_hint`): every armed pick
##     (a verb pick) answers a click on a non-target through that ONE path. The hint goes when the
##     pick ends or the pointer moves to another hex.
##   • `_host` — the HUD CanvasLayer, so this `RefCounted` has a node to parent the banner into (a
##     `RefCounted` cannot `add_child`). The banner is parented into the host's `LayoutRoot` (NOT the
##     bare CanvasLayer) so it keeps insetting with the reserved-edge docks exactly as before.
##   • `_resolve_assign_band_fn` — `_resolve_assign_band` STAYS on HudLayer (DrawerComposeController
##     injects it too). Reached through a typed adapter (`Callable.call` returns `Variant`, which trips
##     warnings-as-errors).
##   • `_after_pending_change_fn` — `_after_pending_change` STAYS on HudLayer (the `_emit_assign_labor`
##     pending path owns it); the move-band dispatch injects it.
##   • An armed verb pick's `commit` Callable — handed in by the sheet that armed it
##     (`BandPanelController._build_verb_send`), so the pick sends the sheet's order without holding
##     the panel controller.

# --- The controller's OWN signals (HudLayer connects + relays each; see the class header) ---
# Targeting state changed — relayed to HudLayer.targeting_changed (→ MapView.set_targeting).
signal targeting_changed(info: Dictionary)
# A move-band destination was picked — relayed to HudLayer.move_band_requested.
signal move_band_requested(payload: Dictionary)
# A scouting party was sent to a tile — relayed to HudLayer.send_expedition_requested.
signal send_expedition_requested(payload: Dictionary)
# The PLAYER backed out of an armed verb pick (banner Cancel / Esc / right-click). HudLayer routes it
# to `BandPanelController.on_verb_pick_cancelled`: ONLY the pick is cancelled, and the sheet that armed
# it re-renders un-armed with its values. NOT emitted by `disarm_verb_picks` — that is the verb's owner
# tearing its own pick down.
signal verb_pick_cancelled

## The two pick kinds `_disarm_other_picks` keeps apart.
const PICK_KIND_MOVE := &"move"
const PICK_KIND_VERB := &"verb"

const VERB_PICK_COMMAND_SCOUT := "scout"
const VERB_PICK_COMMAND_TRADE := "trade"
const MOVE_COMMAND := "move"
## The instruction after the band's name, keyed by the banner's command.
const BANNER_INSTRUCTIONS := {
	HudArmyVocab.PICK_COMMAND_MARCH: HudArmyVocab.PICK_INSTRUCTIONS[HudArmyVocab.PICK_COMMAND_MARCH],
	HudArmyVocab.PICK_COMMAND_RAID: HudArmyVocab.PICK_INSTRUCTIONS[HudArmyVocab.PICK_COMMAND_RAID],
	HudMusterVocab.PICK_COMMAND: HudMusterVocab.PICK_INSTRUCTION,
	MOVE_COMMAND: "click a destination tile",
	VERB_PICK_COMMAND_SCOUT: "click a tile to scout toward",
	HudStoresVocab.STOREHOUSE_PICK_COMMAND: HudStoresVocab.STOREHOUSE_PICK_INSTRUCTION,
	VERB_PICK_COMMAND_TRADE: "click a band to trade with",
}
## A verb pick's pending-dict keys.
const VERB_PICK_BAND_KEY := "band"
const VERB_PICK_MISSION_KEY := "mission"
## The sheet's commit, `func(target: Dictionary) -> String`: sends the order and answers
## `PICK_COMMITTED`, or answers a refusal to post while the pick stays armed.
const PICK_COMMIT_KEY := "commit"
## The banner's hover detail, `func(tile_info: Dictionary) -> String`; `""` keeps the base prompt.
const PICK_HOVER_KEY := "hover"
## What a commit answers when the order went.
const PICK_COMMITTED := ""
## The refusal hint rides this far below-right of the pointer so it never sits under it.
const PICK_HINT_CURSOR_OFFSET := Vector2(16.0, 20.0)
const PICK_HINT_FONT_SIZE := 14
## Above every HUD surface the pick can be armed over.
const PICK_HINT_Z_INDEX := 100
## Hovered-tile answer when the pointer is off the map.
const NO_HINT_TILE := Vector2i(-1, -1)
## The target dictionary a commit is handed: the clicked tile (Scout), the tied band standing there
## (Trade).
const PICK_TILE_KEY := "tile"
## The clicked tile's whole info dict, beside its coordinates.
const PICK_TILE_INFO_KEY := "tile_info"
const PICK_DESTINATION_KEY := "destination"
## The targeting descriptor's PASSIVE flag: the highlight an open Trade sheet draws while NO
## pick is armed. MapView glows the sheet's eligible targets exactly as it does for the armed pick, but
## the flag keeps it from counting as targeting — no banner, Esc and every other click behave normally,
## and only a click on a highlighted target is captured (it PRE-SELECTS the sheet's target).
const TARGETING_PASSIVE_KEY := "passive"
## The descriptor's explicit highlight set, `Array[Vector2i]` — the hexes a Trade sheet's pick would
## accept (the bands this one holds a LIVE tie with). MapView rings each and, under the passive
## highlight, captures a click on one.
const TARGETING_HIGHLIGHT_TILES_KEY := "highlight_tiles"
## Where `set_preselect` files the open sheet's mission (Trade), which decides what the passive
## highlight glows and what a click on it resolves.
const PRESELECT_MISSION_KEY := "mission"

# --- Collaborators handed in by HudLayer (the SAME instances it holds) ---
var _band_labor: HudBandLaborState = null
var _drawercompose: DrawerComposeController = null
# The HUD CanvasLayer, so this RefCounted has a node to parent the banner into.
var _host: Node = null

# --- Retained HudLayer helpers, injected (see the class header) ---
var _resolve_assign_band_fn: Callable
var _after_pending_change_fn: Callable

# --- Owned state (moved off HudLayer) ---
# Move-band targeting: the pending band-relocation tile pick. {} when inactive. Holds the band dict.
var _pending_move_band: Dictionary = {}
# The verb TILE pick (Scout / a war party / March on...): {band, mission, commit, hover} while armed, {} when inactive. The
# valid click hands its target to `commit`, which sends the order.
var _pending_verb_pick: Dictionary = {}
# The cursor hint a refused pick click shows (`show_pick_hint`) and the hex it was shown over.
var _pick_hint: PanelContainer = null
var _pick_hint_label: Label = null
var _pick_hint_tile: Vector2i = Vector2i(-1, -1)
var _targeting_banner: PanelContainer = null
## The banner's gap below the top of the room it floats in (`LayoutRoot`'s top plus any overlay on that edge).
const BANNER_TOP_MARGIN := 12.0
## How far below `LayoutRoot`'s top the overlays on the top edge reach (the event bar), set by the HUD: the banner
## starts under them instead of across them.
var _banner_top_extra := 0.0
var _banner_center: Control = null
var _targeting_banner_label: RichTextLabel = null
# The hex under the pointer, as MapView last reported it — what the hover detail, the move warning and
# the pick hint read.
var _hovered_tile_info: Dictionary = {}
# The PRE-SELECTION an open Trade sheet registers (`set_preselect`): {band, mission, choose}
# while the sheet is open, {} otherwise. `choose` is the sheet's `func(target: Dictionary)` taking the
# same target dictionary a commit does (`PICK_HERD_KEY` / `PICK_DESTINATION_KEY`).
var _preselect: Dictionary = {}
# The descriptor last handed to MapView (`targeting_changed`) — what `refresh_live_targets` compares a
# recomputed one against, so a snapshot that moved nothing re-emits nothing.
var _last_targeting_info: Dictionary = {}

func _init(band_labor: HudBandLaborState,
		drawercompose: DrawerComposeController, host: Node,
		resolve_assign_band: Callable, after_pending_change: Callable) -> void:
	_band_labor = band_labor
	_drawercompose = drawercompose
	_host = host
	_resolve_assign_band_fn = resolve_assign_band
	_after_pending_change_fn = after_pending_change

# ---- Typed adapter over the one injected HudLayer helper with a return value -------------------

## Resolve the band a targeting flow acts on (the selected player band, else the faction default).
## Retained on HudLayer because DrawerComposeController injects it too. Reached through this typed
## adapter rather than called raw — `Callable.call` returns `Variant`, which trips warnings-as-errors.
func _resolve_assign_band() -> Dictionary:
	return _resolve_assign_band_fn.call()

# ---- The floating targeting banner --------------------------------------------------------------

## Build the top-centre targeting banner (lazily). It floats above the map, telling the player what to
## click next and offering Cancel — the primary targeting feedback. Parented into the HUD's LayoutRoot
## (so it insets with the reserved-edge docks), which a RefCounted reaches through the host node.
func _ensure_targeting_banner() -> void:
	if _targeting_banner != null:
		return
	var center := CenterContainer.new()
	center.name = "TargetingBannerCenter"
	center.anchor_left = 0.0
	center.anchor_right = 1.0
	center.anchor_top = 0.0
	center.anchor_bottom = 0.0
	center.offset_top = BANNER_TOP_MARGIN + _banner_top_extra
	_banner_center = center
	# Anchored to the top edge with zero anchored height; grow downward so the
	# container takes its child's (the banner's) height instead of a 0/negative
	# rect that could clip it.
	center.grow_vertical = Control.GROW_DIRECTION_END
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var layout_root := _host.get_node_or_null(^"LayoutRoot")
	layout_root.add_child(center)

	var banner := PanelContainer.new()
	banner.name = "TargetingBanner"
	banner.add_theme_stylebox_override("panel", HudStyle.banner_stylebox())
	banner.visible = false
	center.add_child(banner)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	banner.add_child(hbox)

	var reticle := Label.new()
	reticle.text = "⌖"  # ⌖ target reticle
	reticle.add_theme_color_override("font_color", HudStyle.SIGNAL)
	reticle.add_theme_font_size_override("font_size", 20)
	reticle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hbox.add_child(reticle)

	var label := RichTextLabel.new()
	label.name = "TargetingLabel"
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_stylebox_override("normal", HudStyle.empty_stylebox())
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hbox.add_child(label)

	var cancel := Button.new()
	cancel.text = "Cancel  (Esc)"
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(cancel_active_targeting)
	hbox.add_child(cancel)

	_targeting_banner = banner
	_targeting_banner_label = label

## Start the banner below the top-edge overlays (the event bar): `extra` is how far they reach under `LayoutRoot`'s top.
func set_banner_top_extra(extra: float) -> void:
	_banner_top_extra = maxf(extra, 0.0)
	if _banner_center != null:
		_banner_center.offset_top = BANNER_TOP_MARGIN + _banner_top_extra

## Recompute targeting state from the pending flows, update the banner, and notify listeners
## (HudLayer relays targeting_changed -> MapView). Call after any pending change.
func _refresh_targeting() -> void:
	_ensure_targeting_banner()
	var info := _current_targeting_info()
	if info.is_empty() or bool(info.get(TARGETING_PASSIVE_KEY, false)):
		_targeting_banner.visible = false
		clear_pick_hint()
	else:
		_targeting_banner.visible = true
		_targeting_banner_label.text = _targeting_banner_bbcode(info)
	_last_targeting_info = info
	targeting_changed.emit(info)

## **THE HIGHLIGHT AND THE PICK FOLLOW THE WORLD, NOT THE MOMENT THE FORM OPENED.** Called by HudLayer
## whenever a snapshot re-ingests the bands or the ties. The Trade rings are an explicit
## tile set (`known_band_tiles`), so they go stale the turn a tied band moves — and `MapView.highlighted_at` captures clicks off that
## set while `_try_preselect` resolves live, so a stale set is a click the map captures and the sheet
## then ignores. Each armed or passive flow's band is re-read from the live roster, the descriptor is
## recomputed, and MapView is told only when it CHANGED (a re-emit restarts the reticle pulse).
func refresh_live_targets() -> void:
	if _pending_verb_pick.is_empty() and _preselect.is_empty():
		return
	_refresh_live_band(_pending_verb_pick, VERB_PICK_BAND_KEY)
	_refresh_live_band(_preselect, "band")
	if _current_targeting_info() != _last_targeting_info:
		_refresh_targeting()

## Swap `pending[key]`'s band for the roster's current copy of it (same `entity`), when it is there.
func _refresh_live_band(pending: Dictionary, key: String) -> void:
	if pending.is_empty():
		return
	var band: Dictionary = pending.get(key, {})
	var live := _band_labor.player_band_by_entity(int(band.get("entity", -1)))
	if not live.is_empty():
		pending[key] = live.duplicate(true)

## The banner's TEXT alone — a hover changes what it says, never what MapView
## draws, so this does not re-emit `targeting_changed`.
func _refresh_banner_text() -> void:
	var info := _current_targeting_info()
	if info.is_empty() or _targeting_banner_label == null or bool(info.get(TARGETING_PASSIVE_KEY, false)):
		return
	_targeting_banner_label.text = _targeting_banner_bbcode(info)

## The banner as the player reads it now — `""` while nothing is targeting. What the harnesses judge.
func banner_text() -> String:
	if _targeting_banner_label == null or not _targeting_banner.visible:
		return ""
	return _targeting_banner_label.get_parsed_text()

## MapView reported the hex under the pointer (`{}` off the map). An armed Move re-states
## its banner for it.
func note_hover(tile_info: Dictionary) -> void:
	_hovered_tile_info = tile_info
	if _pick_hint != null and _pick_hint.visible and _hover_tile() != _pick_hint_tile:
		clear_pick_hint()
	_refresh_banner_text()

func _hover_tile() -> Vector2i:
	if _hovered_tile_info.is_empty():
		return NO_HINT_TILE
	return Vector2i(int(_hovered_tile_info.get("x", -1)), int(_hovered_tile_info.get("y", -1)))

## **THE ONE REFUSAL PATH.** A click on something an armed pick cannot take shows `text` beside the cursor
## and leaves the pick armed. It is not filed anywhere: no feed row, no dock event.
func show_pick_hint(text: String) -> void:
	_ensure_pick_hint()
	_pick_hint_label.text = text
	_pick_hint_tile = _hover_tile()
	_pick_hint.visible = true
	# Kept inside the window so a click at an edge never pushes the hint off screen.
	var viewport := _host.get_viewport()
	var at := viewport.get_mouse_position() + PICK_HINT_CURSOR_OFFSET
	var room := viewport.get_visible_rect().size - _pick_hint.get_combined_minimum_size()
	_pick_hint.position = Vector2(clampf(at.x, 0.0, maxf(room.x, 0.0)), clampf(at.y, 0.0, maxf(room.y, 0.0)))

func clear_pick_hint() -> void:
	if _pick_hint != null:
		_pick_hint.visible = false

## The hint as the player reads it; `""` when none is up. What the harnesses judge.
func pick_hint_text() -> String:
	if _pick_hint == null or not _pick_hint.visible:
		return ""
	return _pick_hint_label.text

func _ensure_pick_hint() -> void:
	if _pick_hint != null:
		return
	var hint := PanelContainer.new()
	hint.name = "PickHint"
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.z_index = PICK_HINT_Z_INDEX
	hint.add_theme_stylebox_override("panel", HudStyle.banner_stylebox())
	hint.visible = false
	var label := Label.new()
	label.add_theme_font_size_override("font_size", PICK_HINT_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.WARN)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_child(label)
	_host.add_child(hint)
	_pick_hint = hint
	_pick_hint_label = label

## True while any command-targeting flow is armed. The ESC pause menu (Main._unhandled_input) checks
## this so it yields ESC to MapView's targeting-cancel path instead of stealing it to open the menu.
## The PASSIVE highlight is not targeting.
func is_targeting_active() -> bool:
	var info := _current_targeting_info()
	return not info.is_empty() and not bool(info.get(TARGETING_PASSIVE_KEY, false))

## **AN OPEN TRADE SHEET HIGHLIGHTS EVERY TARGET ITS PICK WOULD ACCEPT** — the bands tied LIVE to this one — for as long as the sheet is open, armed or not, and a click on a
## highlighted target PRE-SELECTS it (`choose`, `func(target)`) without committing or selecting.
## Re-registering for the same band and mission only swaps `choose` in place, since the sheet
## re-registers on every render.
func set_preselect(band: Dictionary, mission: String, choose: Callable) -> void:
	var same := not _preselect.is_empty() \
		and int((_preselect.get("band", {}) as Dictionary).get("entity", -1)) \
			== int(band.get("entity", -2)) \
		and String(_preselect.get(PRESELECT_MISSION_KEY, "")) == mission
	_preselect = {"band": band.duplicate(true), PRESELECT_MISSION_KEY: mission,
		PICK_COMMIT_KEY: choose}
	# A re-registration for the same band and mission still re-states the highlight when the set it
	# derives has moved (a tied band walked) — compared, so an unchanged render re-emits nothing.
	if not same or _current_targeting_info() != _last_targeting_info:
		_refresh_targeting()

## **HAND THE OPEN SHEET A TARGET AS IF THE MAP HAD CLICKED IT** — the `choose` callable the sheet
## registered with `set_preselect`, called with the dictionary a pre-selection click would send (for
## Trade, `PICK_DESTINATION_KEY`). The Peoples tab's `Trade` link is its caller. False with no sheet
## open to take it.
func choose_preselected(target: Dictionary) -> bool:
	var choose: Callable = _preselect.get(PICK_COMMIT_KEY, Callable())
	if not choose.is_valid():
		return false
	choose.call(target)
	return true

## The sheet closed: the highlight and its pre-selection go with it.
func clear_preselect() -> void:
	if _preselect.is_empty():
		return
	_preselect = {}
	_refresh_targeting()

## Is the passive highlight up? What the harnesses judge the highlight by.
func is_preselect_on() -> bool:
	return bool(_current_targeting_info().get(TARGETING_PASSIVE_KEY, false))

## The hexes holding a band the PEOPLE knows other than `band` itself — where a Trade pick would resolve,
## and so what the Trade sheet highlights. Visible bands where they stand, remembered ones at the freshest
## sighting any of the player's bands holds (`HudBandLaborState.known_bands`, the one reading).
func known_band_tiles(band: Dictionary) -> Array[Vector2i]:
	var tiles: Array[Vector2i] = []
	for known in _band_labor.known_bands(int(band.get("band_id", HudConst.NO_BAND_ID))):
		var tile: Vector2i = (known as Dictionary)["tile"]
		if tile.x >= 0 and tile.y >= 0 and not tiles.has(tile):
			tiles.append(tile)
	return tiles

## The active targeting descriptor, or {} when nothing is targeting. Move-band is the one flow that
## needs a destination tile; send-expedition also a tile.
func _current_targeting_info() -> Dictionary:
	if not _pending_move_band.is_empty():
		var pos: Array = Array(_pending_move_band.get("pos", []))
		var ox := int(pos[0]) if pos.size() == 2 else int(_pending_move_band.get("current_x", -1))
		var oy := int(pos[1]) if pos.size() == 2 else int(_pending_move_band.get("current_y", -1))
		return {
			"active": true,
			"command": MOVE_COMMAND,
			"need": "tile",
			"origin_x": ox,
			"origin_y": oy,
			"context_label": HudFormat.band_name(_pending_move_band),
		}
	if not _pending_verb_pick.is_empty():
		var band: Dictionary = _pending_verb_pick.get(VERB_PICK_BAND_KEY, {})
		var pos: Array = Array(band.get("pos", []))
		var ox := int(pos[0]) if pos.size() == 2 else int(band.get("current_x", -1))
		var oy := int(pos[1]) if pos.size() == 2 else int(band.get("current_y", -1))
		# Scout arms this for its destination and Trade for its `Choose who`; the army's March on... and a
		# war party arm the same pick under their own command word (`HudArmyVocab.PICK_COMMANDS`).
		var info := {
			"active": true,
			"command": String(_pick_commands().get(
				String(_pending_verb_pick.get(VERB_PICK_MISSION_KEY, "")), VERB_PICK_COMMAND_SCOUT)),
			"need": "tile",
			"origin_x": ox,
			"origin_y": oy,
			"context_label": HudFormat.band_name(band),
		}
		if band.has(HudArmyVocab.PICK_TITLE_KEY):
			info[HudArmyVocab.PICK_TITLE_KEY] = band[HudArmyVocab.PICK_TITLE_KEY]
			info[HudArmyVocab.PICK_PROMPT_KEY] = band.get(HudArmyVocab.PICK_PROMPT_KEY, "")
			info["context_label"] = ""
		# A band to trade with is picked from the ones this people knows, so they are ringed.
		if String(_pending_verb_pick.get(VERB_PICK_MISSION_KEY, "")) == HudComposeVocab.COMPOSE_MISSION_TRADE:
			info[TARGETING_HIGHLIGHT_TILES_KEY] = known_band_tiles(band)
		return info
	if not _preselect.is_empty():
		var band: Dictionary = _preselect.get("band", {})
		return {
			"active": true,
			TARGETING_PASSIVE_KEY: true,
			"command": VERB_PICK_COMMAND_TRADE,
			"need": "tile",
			"origin_x": SourceForecast.band_tile(band).x,
			"origin_y": SourceForecast.band_tile(band).y,
			"context_label": HudFormat.band_name(band),
			TARGETING_HIGHLIGHT_TILES_KEY: known_band_tiles(band),
		}
	return {}

## The army picks' mission -> command words, plus the storehouse's (#1077) and trade's.
func _pick_commands() -> Dictionary:
	var commands: Dictionary = HudArmyVocab.PICK_COMMANDS.duplicate()
	commands[HudStoresVocab.STOREHOUSE_PICK_MISSION] = HudStoresVocab.STOREHOUSE_PICK_COMMAND
	commands[HudComposeVocab.COMPOSE_MISSION_TRADE] = VERB_PICK_COMMAND_TRADE
	return commands

func _targeting_banner_bbcode(info: Dictionary) -> String:
	if info.has(HudArmyVocab.PICK_TITLE_KEY):
		return _titled_banner_bbcode(info)
	var cmd := String(info.get("command", "")).to_upper()
	var need := String(info.get("need", ""))
	var ctx := String(info.get("context_label", ""))
	var loc := ""
	if need == "band":
		loc = "  [color=#%s](%d, %d)[/color]" % [
			HudStyle.INK_DIM_HEX, int(info.get("origin_x", 0)), int(info.get("origin_y", 0)),
		]
	var instruction := ""
	if need == "band":
		instruction = "click a band to send it here"
	else:
		instruction = String(BANNER_INSTRUCTIONS.get(String(info.get("command", "")),
			"click a tile to survey"))
	# ⛔ **A LONG MOVE THAT LEAVES THINGS BEHIND SAYS SO, IN AMBER, BEFORE THE CLICK** (#732). Only on
	# an armed Move, and only over a hex past the band's ferry reach when the sim's own forecast says
	# something would be dropped — the base prompt is untouched everywhere else.
	var move_parts := move_hover_parts()
	if not move_parts.is_empty():
		var shed := ""
		if move_parts.has("stores"):
			shed = "[color=#%s]%s[/color]" % [HudStyle.INK_HEX, String(move_parts["stores"])]
		if move_parts.has("left"):
			if shed != "":
				shed += " [color=#%s]%s[/color] " % [HudStyle.INK_DIM_HEX, HudComposeVocab.MOVE_PARTS_JOIN.strip_edges()]
			shed += "[color=#%s]%s[/color]" % [HudStyle.WARN_HEX, String(move_parts["left"])]
		return "[color=#%s]%s[/color]  [color=#%s]%s[/color] [color=#%s]%s[/color] %s" % [
			HudStyle.SIGNAL_HEX, cmd, HudStyle.INK_HEX, ctx, HudStyle.INK_DIM_HEX,
			HudComposeVocab.VERB_HOVER_ARROW, shed,
		]
	var detail := _hover_detail()
	if detail != "":
		# **THE HOVER STATES WHAT THE CLICK WOULD COMMIT TO** — `RAID Saltmarch → <target>`.
		return "[color=#%s]%s[/color]  [color=#%s]%s[/color] [color=#%s]%s[/color] [color=#%s]%s[/color]" % [
			HudStyle.SIGNAL_HEX, cmd, HudStyle.INK_HEX, ctx, HudStyle.INK_DIM_HEX,
			HudComposeVocab.VERB_HOVER_ARROW, HudStyle.INK_HEX, detail,
		]
	return "[color=#%s]%s[/color]  [color=#%s]%s[/color]%s   [color=#%s]— %s[/color]" % [
		HudStyle.SIGNAL_HEX, cmd, HudStyle.INK_HEX, ctx, loc, HudStyle.INK_DIM_HEX, instruction,
	]

## A pick that names its own banner: the title, then the prompt, or the hovered hex's line and its amber warning.
func _titled_banner_bbcode(info: Dictionary) -> String:
	var detail := _hover_detail()
	if detail == "":
		detail = String(info.get(HudArmyVocab.PICK_PROMPT_KEY, ""))
	var line := "[color=#%s]%s[/color]   [color=#%s]%s[/color]" % [HudStyle.INK_HEX,
		String(info[HudArmyVocab.PICK_TITLE_KEY]), HudStyle.INK_DIM_HEX, detail]
	var answer: Variant = _hover_answer()
	if answer is Dictionary and String((answer as Dictionary).get(HudArmyVocab.PICK_HOVER_WARN, "")) != "":
		line += "   [color=#%s]%s[/color]" % [HudStyle.WARN_HEX, String(answer[HudArmyVocab.PICK_HOVER_WARN])]
	return line

## **WHAT AN ARMED MOVE WOULD DO WITH WHAT THE BAND CANNOT CARRY, AT THE HOVERED HEX** (#732, #1077):
## `{"stores": "Goes into stores: 40 food, 6 gear", "left": "Left behind: 120 food"}`, each key present only
## when non-empty; `{}` when the hex is within the band's reach or nothing would be shed.
##
## ⛔ **NO CLIENT MIRROR OF THE SHEDDING RULE.** The sim publishes its own forecast of a long move on the
## cohort (`long_move_stores_*` = what stores in reach take, `long_move_leaves_*` = what is lost, both
## computed by the very function the move runs); the client decides only WHETHER the hovered hex is a long
## move -- hex distance past `move_ferry_reach_tiles`, wrap-aware -- and then quotes the published numbers.
## A detached party keeps its own rules (its forecast is always 0). Whole numbers: food and materials are
## rounded for display, the item count already is.
func move_hover_parts() -> Dictionary:
	if _pending_move_band.is_empty() or _hovered_tile_info.is_empty():
		return {}
	var band := _pending_move_band
	if bool(band.get("is_expedition", false)):
		return {}
	var stores := _move_shed_text(band, HudComposeVocab.MOVE_STORES_FOOD_KEY,
		HudComposeVocab.MOVE_STORES_ITEMS_KEY, HudComposeVocab.MOVE_STORES_MATERIALS_KEY,
		HudComposeVocab.MOVE_STORES_FORMAT)
	var left := _move_shed_text(band, HudComposeVocab.MOVE_LEAVES_FOOD_KEY,
		HudComposeVocab.MOVE_LEAVES_ITEMS_KEY, HudComposeVocab.MOVE_LEAVES_MATERIALS_KEY,
		HudComposeVocab.MOVE_LEFT_BEHIND_FORMAT)
	if stores == "" and left == "":
		return {}
	var origin := SourceForecast.band_tile(band)
	var x := int(_hovered_tile_info.get("x", -1))
	var y := int(_hovered_tile_info.get("y", -1))
	if x < 0 or y < 0 or origin.x < 0 or origin.y < 0:
		return {}
	var reach := int(band.get(HudComposeVocab.MOVE_FERRY_REACH_KEY, 0))
	if _hex_distance_wrapped(origin.x, origin.y, x, y) <= reach:
		return {}
	var parts := {}
	if stores != "":
		parts["stores"] = stores
	if left != "":
		parts["left"] = left
	return parts

## One part of the long-move banner (`""` when its three cohort figures are all nothing).
func _move_shed_text(band: Dictionary, food_key: String, items_key: String, materials_key: String,
		format: String) -> String:
	var food := roundi(float(band.get(food_key, 0.0)))
	var items := int(band.get(items_key, 0))
	var materials := roundi(float(band.get(materials_key, 0.0)))
	var parts: Array[String] = []
	if food > 0:
		parts.append(HudComposeVocab.MOVE_LEAVES_FOOD_FORMAT % food)
	if items > 0:
		parts.append(HudComposeVocab.MOVE_LEAVES_GEAR_FORMAT % items)
	if materials > 0:
		parts.append(HudComposeVocab.MOVE_LEAVES_MATERIALS_FORMAT % materials)
	return format % HudComposeVocab.MOVE_LEAVES_JOIN.join(parts) if not parts.is_empty() else ""

## **WHAT THE ARMED PICK SAYS OVER THE HOVERED HEX**, `""` when it has nothing to say.
func _hover_detail() -> String:
	var answer: Variant = _hover_answer()
	if answer is Dictionary:
		return String((answer as Dictionary).get(HudArmyVocab.PICK_HOVER_TEXT, ""))
	return String(answer)

## The hover's own answer: a line, or `{text, warn}` from a pick that names its own banner.
func _hover_answer() -> Variant:
	if _hovered_tile_info.is_empty():
		return ""
	var hover: Callable = _pending_verb_pick.get(PICK_HOVER_KEY, Callable())
	if not hover.is_valid():
		return ""
	return hover.call(_hovered_tile_info)

## Re-ask the hover for the same hex: an answer about it has landed.
func refresh_hover() -> void:
	_refresh_banner_text()

## Cancel the active targeting (banner Cancel / Esc / right-click all route here). **An armed VERB pick
## is cancelled ALONE** (`verb_pick_cancelled`): the pick is the sheet's last step, so backing out of it
## returns the player to the sheet with its values, and a second Esc closes the sheet.
func cancel_active_targeting() -> void:
	var had_verb := not _pending_verb_pick.is_empty()
	_cancel_pending_move_band()
	disarm_verb_picks()
	if had_verb:
		verb_pick_cancelled.emit()

## Take down any armed verb pick WITHOUT announcing a cancel — the verb's owner closing its own verb
## (a sheet's ✕, a send, a new verb pressed over the old one).
func disarm_verb_picks() -> void:
	_cancel_pending_verb_pick()

## Is a verb pick armed for `mission` — the sheet's send drawn armed?
func is_verb_pick_armed(mission: String) -> bool:
	if not _pending_verb_pick.is_empty():
		return String(_pending_verb_pick.get(VERB_PICK_MISSION_KEY, "")) == mission
	return false

## **ONE PICK IS ARMED AT A TIME, AND THIS IS THE ONLY PLACE THAT SAYS SO.** Every arming entry point
## (`begin_move_band`, `begin_verb_pick`) calls it with its own kind before it
## arms, so the other pending pick comes down first. Without it one click reached every armed
## `_try_*` in `try_dispatch` and sent two orders. The passive highlight (`_preselect`) is not a pick
## and is left alone. A verb pick taken down by a Move is announced as `verb_pick_cancelled`, so the
## sheet that armed it re-renders with its send un-armed. The caller's own `_refresh_targeting`
## re-states the banner and the map once.
func _disarm_other_picks(keep: StringName) -> void:
	var displaced_verb := false
	if keep != PICK_KIND_MOVE:
		_pending_move_band = {}
	if keep != PICK_KIND_VERB and not _pending_verb_pick.is_empty():
		_pending_verb_pick = {}
		displaced_verb = true
	if displaced_verb and keep == PICK_KIND_MOVE:
		verb_pick_cancelled.emit()

# ---- Move-band -----------------------------------------------------------------------------------

## Move-band: enter tile-targeting; the destination click emits move_band_requested. `band` is the
## verb's own band where a surface names one (the Band panel's bar, the bottom panel); empty
## falls back to `_resolve_assign_band` — the selected player band, else the panel band.
func begin_move_band(band: Dictionary = {}) -> void:
	# Targeting asks the player to click the map — a sheet floating over it is a trap (§15).
	if band.is_empty():
		band = _resolve_assign_band()
	if band.is_empty():
		return
	_disarm_other_picks(PICK_KIND_MOVE)
	_pending_move_band = band.duplicate(true)
	_refresh_targeting()

func _cancel_pending_move_band() -> void:
	if _pending_move_band.is_empty():
		return
	_pending_move_band = {}
	_refresh_targeting()

func _try_dispatch_pending_move_band(tile_info: Dictionary) -> void:
	if _pending_move_band.is_empty() or tile_info.is_empty():
		return
	var x := int(tile_info.get("x", -1))
	var y := int(tile_info.get("y", -1))
	if x < 0 or y < 0:
		return
	var band := _pending_move_band
	# The command names the DURABLE `band_id` (see `HudConst.NO_BAND_ID`); the optimistic pending
	# overlay stays filed under the client-local `entity`, which is what every reader of it looks up.
	var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
	var entity := int(band.get("entity", -1))
	if band_id == HudConst.NO_BAND_ID or entity < 0:
		return
	move_band_requested.emit({
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": band_id,
		"x": x,
		"y": y,
		# **THE ROLLBACK HANDLE, NOT A COMMAND TOKEN** — the same seam the labor payload carries. The
		# optimistic move below is written here and the send's outcome is known only in `Main`, so the
		# failure path needs the client-local `entity` the overlay is filed under. `format_move_band`
		# does not read it; `Main._on_hud_move_band` hands it back to `drop_pending_move`.
		"pending_entity": entity,
	})
	_pending_move_band = {}
	_refresh_targeting()
	# Optimistic feedback: mark the destination pending until a newer-turn snapshot confirms.
	_band_labor.record_pending_move(entity, x, y)
	_after_pending_change_fn.call()

# ---- The verb TILE pick (Scout / Trade) ----------------------------------------------------------

## Arm the tile pick for `mission` on `band` — Scout (any tile) or Trade (a tile holding a band this one
## is tied to) — with the sheet's `commit` and, for a war party, its `hover`. **A pick already armed for this
## verb only re-captures** (the callables are swapped in place and the banner re-stated), because the
## sheet re-arms on every render while armed and a re-emitted `targeting_changed` would restart the map's
## reticle pulse under the pointer.
func begin_verb_pick(band: Dictionary, mission: String, commit: Callable,
		hover: Callable = Callable()) -> void:
	if band.is_empty():
		return
	if is_verb_pick_armed(mission) and not _pending_verb_pick.is_empty():
		_pending_verb_pick[VERB_PICK_BAND_KEY] = band.duplicate(true)
		_pending_verb_pick[PICK_COMMIT_KEY] = commit
		_pending_verb_pick[PICK_HOVER_KEY] = hover
		_refresh_banner_text()
		return
	# Targeting asks the player to click the map — a sheet floating over it is a trap (§15).
	_disarm_other_picks(PICK_KIND_VERB)
	_pending_verb_pick = {VERB_PICK_BAND_KEY: band.duplicate(true), VERB_PICK_MISSION_KEY: mission,
		PICK_COMMIT_KEY: commit, PICK_HOVER_KEY: hover}
	_refresh_targeting()

func _cancel_pending_verb_pick() -> void:
	if _pending_verb_pick.is_empty():
		return
	_pending_verb_pick = {}
	_refresh_targeting()

func _try_verb_pick(tile_info: Dictionary) -> void:
	if _pending_verb_pick.is_empty() or tile_info.is_empty():
		return
	var x := int(tile_info.get("x", -1))
	var y := int(tile_info.get("y", -1))
	if x < 0 or y < 0:
		return
	var target := {PICK_TILE_KEY: Vector2i(x, y), PICK_TILE_INFO_KEY: tile_info}
	_commit_pick(_pending_verb_pick, target)

## **THE CLICK COMMITS.** Hands `target` to the armed pick's `commit`; an empty answer means the order
## went and the pick comes down (the commit's own `close_verb_form` has usually taken it already), and
## a refusal is shown as the cursor hint with the pick left armed — the invalid-click rule.
func _commit_pick(pending: Dictionary, target: Dictionary) -> void:
	var commit: Callable = pending.get(PICK_COMMIT_KEY, Callable())
	if not commit.is_valid():
		return
	var refusal := String(commit.call(target))
	if refusal != PICK_COMMITTED:
		show_pick_hint(refusal)
		return
	disarm_verb_picks()

## Wrap-aware odd-r hex distance between two offset tiles, supplying the snapshot's grid geometry to
## the ONE implementation (`SourceForecast.hex_distance_wrapped`). The grid pair lives on `_band_labor`
## (fed by HudLayer.set_grid_dimensions). -1 for an unknown tile.
func _hex_distance_wrapped(a_col: int, a_row: int, b_col: int, b_row: int) -> int:
	return SourceForecast.hex_distance_wrapped(
		a_col, a_row, b_col, b_row, _band_labor.grid_width(), _band_labor.wrap_horizontal())

## The durable `band_id` of the band the PEOPLE knows at (x, y) other than `band` itself, or
## `HudConst.NO_BAND_ID` — what the Trade sheet's pre-selection click resolves. The candidates are exactly
## the ringed ones (`known_band_tiles`); a hex holding several takes the first of `known_bands`' order
## (visible before remembered, then by band id).
func trade_destination_at(band: Dictionary, x: int, y: int) -> int:
	for known in _band_labor.known_bands(int(band.get("band_id", HudConst.NO_BAND_ID))):
		if (known as Dictionary)["tile"] == Vector2i(x, y):
			return int((known as Dictionary)["band_id"])
	return HudConst.NO_BAND_ID

## Send a scouting party of `party_workers` from `band` to `tile` — what the Scout pick's click commits.
##
## **THE KIT RIDES THE PAYLOAD** with the job default beside it, because `Main._kit_token` omits the
## tail when the two agree — which is what lets a composition that never touched the picker emit the
## byte-identical line it emitted before the picker existed.
##
## **THE PACK AND THE STRANGERS ORDER RIDE IT TOO** (early diplomacy): `pack` is the picker's manifest
## rows and `strangers` the order for the first people the party meets (see `HudDealingsVocab`'s
## strangers words; keep, the default, is not spelled on the line).
func send_expedition_to(band: Dictionary, party_workers: int, tile: Vector2i,
		kit_id: String = KitRoster.NO_KIT_ID,
		default_kit_id: String = KitRoster.NO_KIT_ID,
		strangers: String = HudDealingsVocab.STRANGERS_KEEP,
		pack: Array = []) -> void:
	if band.is_empty() or party_workers <= 0 or tile.x < 0 or tile.y < 0:
		return
	send_expedition_requested.emit({
		"faction": int(band.get("faction", HudConst.PLAYER_FACTION_ID)),
		"band_id": int(band.get("band_id", HudConst.NO_BAND_ID)),
		"party_workers": party_workers,
		"x": tile.x,
		"y": tile.y,
		"kit_id": kit_id,
		"default_kit_id": default_kit_id,
		"strangers": strangers,
		"pack": pack,
	})

# ---- Dispatch ------------------------------------------------------------------------------------

## Try to resolve every armed flow against a clicked tile: move-band and the verb tile pick. HudLayer's `notify_targeting_click` (a targeting click, which selects nothing) calls this.
func try_dispatch(tile_info: Dictionary) -> void:
	if not is_targeting_active():
		_try_preselect(tile_info)
		return
	_try_dispatch_pending_move_band(tile_info)
	_try_verb_pick(tile_info)

## **THE PASSIVE HIGHLIGHT'S CLICK PRE-SELECTS, IT DOES NOT COMMIT.** A click MapView captured on a
## highlighted target hands the sheet the same target dictionary the armed pick's commit would get —
## the tied band standing there. Nothing is sent and nothing is selected.
func _try_preselect(tile_info: Dictionary) -> void:
	if _preselect.is_empty() or tile_info.is_empty():
		return
	var band: Dictionary = _preselect.get("band", {})
	var choose: Callable = _preselect.get(PICK_COMMIT_KEY, Callable())
	if not choose.is_valid():
		return
	var x := int(tile_info.get("x", -1))
	var y := int(tile_info.get("y", -1))
	var destination := trade_destination_at(band, x, y)
	if destination != HudConst.NO_BAND_ID:
		choose.call({PICK_TILE_KEY: Vector2i(x, y), PICK_DESTINATION_KEY: destination})
