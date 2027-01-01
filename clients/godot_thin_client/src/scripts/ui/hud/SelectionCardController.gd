class_name SelectionCardController
extends RefCounted

## The IDENTITY/LIST half of the selection card (HUD decomposition Phase 2b, docs/plan_hud_decomposition.md):
## the tile-card header, the pinned condition-chip strip, and the whole roster / subject list — plus the
## roster-row clicks and the fresh-hex auto-select. It is the STATE-ISOLATED half — zero drawer coupling,
## zero shared compose/band-tint state — so it split off the monolith cleanly ahead of the drawer (Phase 2c).
##
## Built on the LegendController / FactionReadouts / TurnOrbController idiom: HudLayer holds one as
## `_selectioncard`, hands it the three card nodes + the two shared `RefCounted` state models (BY REFERENCE —
## both HudLayer and this controller hold the SAME `HudSelectionState` / `HudBandLaborState` instances), and
## RELAYS this controller's own `roster_occupant_selected` onto the HudLayer signal Main connects to.
##
## The row-click seam: a click changes the LIT subject, which must re-render BOTH the list accent (here) AND
## the drawer (HudLayer). So a click mutates `_selection` and emits `subject_changed`; HudLayer connects it and
## drives the whole re-render (close the compose sheet → `_render_selection_panel`, which calls back into
## `render()` + then the drawer). The auto-pick emits only `roster_occupant_selected` (it is already mid-render).
##
## The Phase-2a in-place diff travels intact: the chip / row updaters and their `_tile_chip_slots` /
## `_subject_row_keys` caches move WITH the code, so a same-tile restate still patches nodes in place rather
## than tearing them down (the flash `tile_panel_no_flash` guards).

# --- The controller's OWN signals (HudLayer connects each; see the class header) ---
# The lit subject changed via a roster/land CLICK — HudLayer closes the compose sheet + re-renders the panel.
signal subject_changed
# A roster subject was selected — relayed onto HudLayer.roster_occupant_selected → Main → MapView.select_occupant.
signal roster_occupant_selected(kind: String, id: Variant)
## An OWN unit's row was chosen (or auto-picked): the HUD opens the order of battle on it. The payload is the
## `ArmyTree.armies_on_tile` row; the unit to open is its `id` (the lowest unit above all of mine on the hex).
signal army_unit_requested(row: Dictionary)
## A "Battle this turn" row was chosen: open that battle's panel (`{id, title}`), and the map's ring re-anchors on it.
signal battle_requested(id: int)

# --- Collaborators handed in by HudLayer ---
var _tile_panel: PanelCard = null
var _tile_chips: HFlowContainer = null
var _subject_list: VBoxContainer = null
# The SAME instances HudLayer holds — pure data, no scene refs. This controller reads + mutates them.
var _selection: HudSelectionState = null
var _band_labor: HudBandLaborState = null
# --- Owned Phase-2a in-place-diff caches (moved off HudLayer) ---
# The ordered chip-slot keys + the ordered roster-row keys (identity + structural flags) last rendered, so an
# unchanged restate patches the existing nodes rather than freeing + rebuilding them (the reflow that flashes).
var _tile_chip_slots: Array = []
## The armies on a hex: `Callable(x, y) -> Array` of `ArmyTree.armies_on_tile` rows (one per people), set by the HUD (this controller
## holds neither the army section nor the order of battle).
## The latest sighted set, which a force is gathered from (`refresh_army` keeps it).
var _sighted_cache: Array = []
var _units_provider: Callable = Callable()
var _subject_row_keys: Array = []
## The battles held on a hex: `Callable(x, y) -> [{id, title}]` (`BattleController.battles_on_tile`), set by the HUD.
var _battles_provider: Callable = Callable()

func _init(tile_panel: PanelCard, tile_chips: HFlowContainer, subject_list: VBoxContainer,
		selection: HudSelectionState, band_labor: HudBandLaborState) -> void:
	_tile_panel = tile_panel
	_tile_chips = tile_chips
	_subject_list = subject_list
	_selection = selection
	_band_labor = band_labor

## The identity/list render, driven from HudLayer._render_selection_panel: assemble the hex's roster, draw the
## tile-card header + chips, auto-select the fresh-hex subject, and (re)build the subject list. The DRAWER is
## rendered by HudLayer afterwards — this owns everything above it. HudLayer already guards on the drawer nodes
## before calling in, so this needs no `tile_detail` check.
func render(tile_info: Dictionary) -> void:
	if _tile_panel == null:
		return
	_assemble_roster(tile_info)
	_render_tile_card(tile_info)
	_resolve_auto_selected_subject()
	_rebuild_subject_list()

## Assemble the roster for the current hex from the tile's `units`/`herds`, then
## ensure the currently-selected occupant is represented even when the tile_info
## doesn't list it (an inspector-driven herd selection carries an empty tile_info).
func _assemble_roster(tile_info: Dictionary) -> void:
	# Reset then build in place: the roster arrays are mutated by reference (like the old members),
	# so `find_roster_unit` / `find_roster_herd` see the in-progress roster during assembly.
	_selection.set_roster([], [])
	# Occupants are LIVE state, so on a hex the player cannot currently see they are redacted — MapView
	# fog-gates them out of `tile_info` at source, and this re-reads the SAME state flag it tagged (not
	# a second visibility test) so the roster stays honest no matter who feeds it.
	# THE ONE EXCEPTION: your OWN bands are always listed, even on an Unexplored hex. A scouting party
	# is deliberately excluded from fog reveal server-side, so it ROUTINELY stands on a tile it cannot
	# see — hiding it would delete your own expedition from the roster exactly while you're using it.
	# Mirrors `MapView._unit_hidden_by_fog`, which is the same rule for the map/click side.
	var unseen := tile_contents_unseen(tile_info)
	var units_variant: Variant = tile_info.get("units", [])
	if units_variant is Array:
		for entry in units_variant:
			if entry is Dictionary and (not unseen or HudConst.is_player_unit(entry as Dictionary)):
				_selection.roster_units().append(entry)
	# Wildlife is never ours — an unseen hex lists no herds at all.
	if not unseen:
		var herds_variant: Variant = tile_info.get("herds", [])
		if herds_variant is Array:
			for entry in herds_variant:
				if entry is Dictionary:
					_selection.roster_herds().append(entry)
	if _selection.has_unit() and find_roster_unit(int(_selection.unit().get("entity", -1))).is_empty():
		_selection.roster_units().append(_selection.unit())
	if _selection.has_herd() and find_roster_herd(String(_selection.herd().get("id", ""))).is_empty():
		_selection.roster_herds().append(_selection.herd())

## The card is a verb's form alone: no chips, list or name marks.
var _form_only := false

func set_form_only(alone: bool) -> void:
	if alone == _form_only:
		return
	_form_only = alone
	if alone:
		_show_list(false)
		if _tile_chips != null:
			_tile_chips.visible = false
		if _tile_panel != null:
			_tile_panel.set_header_trailing([])
	elif not _selection.tile_info().is_empty():
		_render_tile_card(_selection.tile_info())
		_rebuild_subject_list()

## The card's chrome: the coordinates as the title, and the pinned chip strip. The terrain ROWS
## are no longer here — they are the land subject's drawer content, rendered by HudLayer's
## `_render_subject_drawer` when the land row is the lit one.
func _render_tile_card(tile_info: Dictionary) -> void:
	if _tile_panel == null:
		return
	if _form_only:
		return
	_render_people_marks(tile_info)
	_build_tile_chips(tile_info)

## **WHO ELSE WORKS HERE** (#844): the name of each other people with a place on this hex, on the title line, in that people's
## colour beside a small hex outline. Where the place is a shared site (or we are hostile with them) the name is a link that opens
## the "Shared sites" screen on that place; otherwise it is a plain label.
signal people_mark_pressed(people: int, hex: Vector2i)

## `(hex: Vector2i) -> Array` of `{people, link}` for the peoples (not us) with a place there; set by the HUD.
var _peoples_on_hex: Callable = Callable()

func set_peoples_on_hex(provider: Callable) -> void:
	_peoples_on_hex = provider

## The warn-off section changed: redraw the marks for the hex on show.
func refresh_people_marks() -> void:
	if _tile_panel != null and _tile_panel.visible and not _form_only:
		_render_people_marks(_selection.tile_info())

func _render_people_marks(tile_info: Dictionary) -> void:
	var marks: Array = []
	if not tile_info.is_empty() and _peoples_on_hex.is_valid():
		var hex := Vector2i(int(tile_info.get("x", -1)), int(tile_info.get("y", -1)))
		for entry in _peoples_on_hex.call(hex):
			marks.append(_people_mark(int(entry["people"]), hex, bool(entry["link"])))
	_tile_panel.set_header_trailing(marks)

func _people_mark(people: int, hex: Vector2i, link: bool) -> Control:
	if not link:
		return _people_label(people)
	var button := LookStyle.link(FactionMark.faction_name(people), Callable(), HudWarnVocab.NAME_CHIP_FONT_SIZE)
	for item in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(item, WarnOffPlaces.people_color(people))
	button.name = HudWarnVocab.NAME_CHIP_PREFIX + str(people)
	button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.tooltip_text = HudWarnVocab.NAME_TIP
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta(DetailCardLook.OWN_DRESS_META, true)
	button.pressed.connect(func() -> void: people_mark_pressed.emit(people, hex))
	return button

## The name of a people that works here but shares nothing with us: in their colour, with no
## hand cursor, no hover and no tip.
func _people_label(people: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = HudWarnVocab.NAME_CHIP_PREFIX + str(people)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var label := Label.new()
	label.name = "Name"
	label.text = FactionMark.faction_name(people)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", HudWarnVocab.NAME_CHIP_FONT_SIZE)
	label.add_theme_color_override("font_color", WarnOffPlaces.people_color(people))
	row.add_child(label)
	return row

## The sight state in plain words — the FULL form, which is the chip's tooltip. "" (FoW off) yields
## no chip at all.
func _tile_sight_value(visibility_state: String) -> String:
	match visibility_state:
		HudConst.VISIBILITY_ACTIVE:
			return HudConst.TILE_SIGHT_ACTIVE
		HudConst.VISIBILITY_DISCOVERED:
			return HudConst.TILE_SIGHT_REMEMBERED
		HudConst.VISIBILITY_UNEXPLORED:
			return HudConst.TILE_SIGHT_UNEXPLORED
		_:
			return ""

## The chip FACE: one or two words. Only the remembered state has a long form to shorten — the
## other two already ARE their short form, so they pass through and cannot drift out of step.
func _tile_sight_chip_value(value: String) -> String:
	return HudConst.TILE_SIGHT_REMEMBERED_SHORT if value == HudConst.TILE_SIGHT_REMEMBERED else value

## Value tint for the Sight chip: in-sight reads live (SIGNAL cyan — the HUD's "this is current" color),
## while both unseen states read dim (INK_DIM). The chip states what you KNOW, not what is wrong, so it
## never borrows the WARN/DANGER palette. (The BBCode-hex twin `DetailFormat.sight_value_hex` lives with
## `DetailFormat.detail_bbcode`, the shared key→tint registry that still consults it.)
func _sight_value_color(value: String) -> Color:
	return HudStyle.SIGNAL if value == HudConst.TILE_SIGHT_ACTIVE else HudStyle.INK_DIM

# ---- The chip strip ---------------------------------------------------------
# Chips carry the tile's STANDING CONDITION — the one-word states you reason with while composing
# an action — pinned above the list so they never scroll away. Numbers stay as rows in the land
# drawer, where their subject is. Each chip is SKIPPED when its field is absent, exactly as the
# equivalent row is: a rehydrated tile must never show an invented rating.
func _build_tile_chips(tile_info: Dictionary) -> void:
	if _tile_chips == null:
		return
	if tile_info.is_empty():
		for child in _tile_chips.get_children():
			child.queue_free()
		_tile_chip_slots = []
		_tile_chips.visible = false
		return
	_tile_chips.visible = true
	var descriptors := _tile_chip_descriptors(tile_info)
	var slots: Array = []
	for descriptor in descriptors:
		slots.append(descriptor["key"])
	# Same SET of chip slots as last render → patch each chip's face/tint/tooltip in place, so a
	# per-snapshot restate never frees + recreates the strip (the reflow that flashes). A slot
	# appearing or disappearing moves the signature → full rebuild.
	if slots == _tile_chip_slots and _tile_chips.get_child_count() == descriptors.size():
		for i in range(descriptors.size()):
			_update_chip(_tile_chips.get_child(i) as PanelContainer, descriptors[i])
		return
	for child in _tile_chips.get_children():
		child.queue_free()
	for descriptor in descriptors:
		_tile_chips.add_child(_make_chip(descriptor["text"], descriptor["tint"], descriptor["tooltip"]))
	_tile_chip_slots = slots

## The ordered chip descriptors for a tile — one entry per PRESENT slot, each carrying a stable `key`
## (so a render can diff the SET of slots) plus the face/tint/tooltip the chip shows. Mirrors the
## build order EXACTLY: sight → habitability → climate → tags → site, each skipped when its field is
## absent, exactly as the equivalent row is.
func _tile_chip_descriptors(tile_info: Dictionary) -> Array:
	var out: Array = []
	var visibility_state := String(tile_info.get("visibility_state", ""))
	var sight_value := _tile_sight_value(visibility_state)
	if sight_value != "":
		# Short face, full sentence on hover — same value behind both, so they cannot disagree.
		out.append({"key": "sight", "text": _tile_sight_chip_value(sight_value),
			"tint": _sight_value_color(sight_value), "tooltip": sight_value})
	# Nothing else is knowable on ground nobody has stood on — not even its biome.
	if visibility_state == HudConst.VISIBILITY_UNEXPLORED:
		return out
	if tile_info.has("habitability"):
		var habitability := float(tile_info["habitability"])
		# Quiet ink for every rating, as on the panel: only ground that kills is red.
		out.append({"key": "habitability", "text": TileHabitability.rating_for(habitability),
			"tint": HudStyle.INK_DIM, "tooltip": ""})
	# **THE CLIMATE CHIP IS ALSO THE LETHAL WARNING** (issue #614). One temperature, one pill: the band
	# name and the death rate are two readings of the SAME number, and that number is already on this
	# face, so the warning is a prefix + `DANGER` here rather than a second chip beside it. See
	# `HudSelectionVocab.CHIP_CLIMATE_LETHAL_PREFIX` for why it merged with climate and NOT with
	# habitability, which stays benign across a 19.5-degree window of killing ground.
	#
	# **Gated on EITHER authority having spoken, not on both.** The band cut points alone used to be
	# the whole condition — no cut points, no chip, which was a cosmetic gap while the warning lived in
	# a pill of its own. Now it would take the only warning off the card, so a published mortality
	# model on lethal ground renders the chip with degrees alone
	# (`CHIP_CLIMATE_DEGREES_ONLY_FORMAT`). Fog is handled for free by the `VISIBILITY_UNEXPLORED`
	# early-return above: temperature is a static property of ground the player has already stood on.
	if tile_info.has("temperature"):
		var climate_temperature := float(tile_info["temperature"])
		var climate_lethal := TileSurvivability.is_lethal(climate_temperature)
		if TileClimate.has_bands() or climate_lethal:
			var climate_face := HudSelectionVocab.CHIP_CLIMATE_FORMAT % [
					TileClimate.band_for(climate_temperature), climate_temperature] \
				if TileClimate.has_bands() \
				else HudSelectionVocab.CHIP_CLIMATE_DEGREES_ONLY_FORMAT % climate_temperature
			out.append({"key": "climate",
				"text": (HudSelectionVocab.CHIP_CLIMATE_LETHAL_PREFIX + climate_face) \
					if climate_lethal else climate_face,
				"tint": HudStyle.DANGER if climate_lethal else HudStyle.INK_DIM,
				"tooltip": _survivability_tooltip(climate_temperature) if climate_lethal else ""})
	var tags_text := String(tile_info.get("tags_text", "")).strip_edges()
	# A tag the climate word already says (`Polar`) is not said twice.
	if tile_info.has("temperature") and TileClimate.has_bands():
		var band := TileClimate.band_for(float(tile_info["temperature"])).to_lower()
		var kept: Array[String] = []
		for tag: String in tags_text.split(HudSelectionVocab.CHIP_TAGS_SEPARATOR, false):
			if tag.to_lower() != band:
				kept.append(tag)
		tags_text = HudSelectionVocab.CHIP_TAGS_SEPARATOR.join(PackedStringArray(kept))
	if tags_text != "" and tags_text.to_lower() != HudSelectionVocab.CHIP_TAGS_NONE:
		out.append({"key": "tags", "text": tags_text, "tint": HudStyle.INK_DIM, "tooltip": ""})
	var site_name := String(tile_info.get("site_name", "")).strip_edges()
	if site_name != "":
		out.append({"key": "site", "text": site_name, "tint": HudStyle.INK_DIM, "tooltip": ""})
	return out

## The LETHAL climate chip's hover: ONE clause naming what the ground does to the people, and the rate
## it does it at. The tail it names comes from the same `is_cold` the ⚠ FACE is chosen by, so face and
## hover cannot disagree about which end of the range this tile fell out of.
##
## It carries NO degrees. They are on the very face this hangs off, and restating them to derive a
## distance is what made the old hover say everything except that people die — see
## `HudSelectionVocab.CHIP_SURVIVABILITY_TOOLTIP_COLD` for what was removed and why.
func _survivability_tooltip(temperature: float) -> String:
	var template := HudSelectionVocab.CHIP_SURVIVABILITY_TOOLTIP_COLD \
		if TileSurvivability.is_cold(temperature) \
		else HudSelectionVocab.CHIP_SURVIVABILITY_TOOLTIP_HEAT
	return template % HudSelectionVocab.survivability_percent_text(
		TileSurvivability.death_rate(temperature))

## Patch an existing chip in place to a new descriptor — the same node the slot held last render, so
## a restate updates the FACE without a teardown. Mirrors `_make_chip`'s tooltip/mouse-filter rule.
func _update_chip(chip: PanelContainer, descriptor: Dictionary) -> void:
	if chip == null:
		return
	var tint: Color = descriptor["tint"]
	var text: String = descriptor["text"]
	var tooltip: String = descriptor["tooltip"]
	chip.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	if tooltip != "" and tooltip != text:
		chip.tooltip_text = tooltip
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
	else:
		chip.tooltip_text = ""
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fill_chip(chip, text, tint)

## Meta on a tile chip: its whole face as the model wrote it (the warning glyph included), whatever drew it.
const CHIP_TEXT_META := &"tile_chip_text"

## One chip: a pill wearing the palette's chip chrome, tinted by the condition it states. An
## optional `tooltip` carries the long form of a condition whose face had to be short; a chip
## without one stays mouse-transparent, exactly as before.
func _make_chip(text: String, tint: Color, tooltip: String = "") -> PanelContainer:
	var chip := PanelContainer.new()
	chip.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if tooltip != "" and tooltip != text:
		chip.tooltip_text = tooltip
		chip.mouse_filter = Control.MOUSE_FILTER_STOP
	_fill_chip(chip, text, tint)
	return chip

## The chip's face: its words alone, the warning glyph left to the ink. The full model string stays on the
## chip as `CHIP_TEXT_META`.
func _fill_chip(chip: PanelContainer, text: String, tint: Color) -> void:
	for child in chip.get_children():
		chip.remove_child(child)
		child.queue_free()
	var label := Label.new()
	label.text = text.trim_prefix(HudSelectionVocab.CHIP_CLIMATE_LETHAL_PREFIX)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", DetailCardLook.color(tint))
	label.add_theme_font_size_override("font_size", HudSelectionVocab.CHIP_FONT_SIZE)
	chip.add_child(label)
	chip.set_meta(CHIP_TEXT_META, text)

## True when the hex's LIVE contents (occupants, workable sources) are unknowable right now — a
## remembered or a never-seen tile. MapView already redacts them from `tile_info` at source (it strips
## `herds`/`units`/`food_module*` and fog-gates `_herds_on_tile`); this re-reads the SAME state flag it
## tagged — not a second visibility test — so every consumer stays honest regardless of who feeds it.
## Terrain rows are exempt by design: geography is remembered knowledge, live contents are not. Public
## because HudLayer's drawer half (`_forage_compose_available` / `_render_unknown_contents_note`) asks it too.
func tile_contents_unseen(tile_info: Dictionary) -> bool:
	var state := String(tile_info.get("visibility_state", ""))
	return state == HudConst.VISIBILITY_DISCOVERED or state == HudConst.VISIBILITY_UNEXPLORED

## The selected hex's coordinates, as the one key an explicit subject choice is remembered against.
func set_units_provider(provider: Callable) -> void:
	_units_provider = provider

func set_battles_provider(provider: Callable) -> void:
	_battles_provider = provider

## The battles held on the selected hex, in the ring's order (id order): `[{id, title}]`.
func battles_here() -> Array:
	if not _battles_provider.is_valid() or _selection.tile_info().is_empty():
		return []
	var tile := _selected_tile_coords()
	return _battles_provider.call(tile.x, tile.y)

## A battle row was chosen: the HUD side, then the map's select-then-cycle re-anchors on it and the panel opens.
func _on_battle_row_pressed(row: Dictionary) -> void:
	apply_battle_row(row)
	emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_BATTLE, int(row["id"]))
	emit_signal("battle_requested", int(row["id"]))
	emit_signal("subject_changed")

## The HUD half of choosing a battle row, with no echo to the map (the map-originated path calls this directly).
func apply_battle_row(row: Dictionary) -> void:
	_selection.note_choice_tile(_selected_tile_coords())
	_selection.select_battle(row.duplicate(true))

## The army rows on the selected hex: one for my people (all my placed units there) and one per other people sighted.
func armies_here() -> Array:
	if not _units_provider.is_valid() or _selection.tile_info().is_empty():
		return []
	var tile := _selected_tile_coords()
	return _units_provider.call(tile.x, tile.y)

## A unit row was chosen. Mine opens the order of battle on that unit; another people's lights the read-only
## army card in the drawer. Either way the map's select-then-cycle re-anchors on the army (`roster_occupant_selected`
## with the `army` kind), which also clears any band/herd id so the next snapshot cannot restore a stale band over it.
func _on_army_row_pressed(row: Dictionary) -> void:
	_select_army_row(row)
	emit_signal("subject_changed")

## A row click (or the single-unit auto-pick): the HUD side, then the map is told so its select-then-cycle
## re-anchors on that army (`ArmyTree.occupant_key` is its id).
func _select_army_row(row: Dictionary) -> void:
	apply_army_row(row)
	emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_ARMY, ArmyTree.occupant_key(row))

## Light the player's own army on the selected hex without opening the order of battle, and tell the map. False when none
## of my units stand there.
func light_own_army() -> bool:
	for row in armies_here():
		if String((row as Dictionary)["side"]) == HudArmyVocab.SIDE_OWN:
			_selection.note_choice_tile(_selected_tile_coords())
			_selection.select_army((row as Dictionary).duplicate(true))
			emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_ARMY, ArmyTree.occupant_key(row))
			return true
	return false

## The HUD half of choosing an army row, with NO echo to the map: mine opens the order of battle on that unit, another
## people's lights the read-only army card. The map-originated path (`Hud.show_army_selection`) calls this directly
## so the map is not told about a selection it just made.
func apply_army_row(row: Dictionary) -> void:
	_selection.note_choice_tile(_selected_tile_coords())
	if String(row["side"]) == HudArmyVocab.SIDE_OWN:
		# My army row is the lit subject (a short card, no Attack) and the order of battle opens on the unit the row
		# is named after. Lighting it replaces any band/herd subject, so no stale card stays up.
		_selection.select_army(row.duplicate(true))
		emit_signal("army_unit_requested", row)
		return
	_select_sighted((row["unit"] as Dictionary).duplicate(true))

## The key a lit sighted army carries when its hex holds a force (`ArmyTree.is_force`): the force's entries, which the drawer
## renders as the force card in place of the single unit's. Absent for a lone unit or once a unit row of the force was opened.
const FORCE_MEMBERS_KEY := "force_members"

## Light a sighted entry: as the force card when two or more in-sight army units of its people stand on its hex, else as
## its own card.
func _select_sighted(army: Dictionary, as_force: bool = true) -> void:
	army.erase(FORCE_MEMBERS_KEY)
	if as_force:
		var members := ArmyTree.force_members(_sighted_cache, army)
		if ArmyTree.is_force(members):
			army[FORCE_MEMBERS_KEY] = members.duplicate(true)
	_selection.select_army(army)

## The in-sight units of `army`'s people on its hex, empty of meaning unless `ArmyTree.is_force`.
func force_members_of(army: Dictionary) -> Array:
	return ArmyTree.force_members(_sighted_cache, army)

## A unit row of the force card: open that unit's own enemy-army card.
func open_force_unit(unit: int) -> void:
	for variant in _sighted_cache:
		if int((variant as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == unit:
			_select_sighted((variant as Dictionary).duplicate(true), false)
			emit_signal("subject_changed")
			return

## **THE ENEMY-ARMY CARD, OPENED FROM A LINK** (the warning / at-the-gates cards' "See their army ›"): lights the read-only
## army card on this sighted entry and tells the map, exactly as the tile card's army row does. The caller has already
## put the selection on the army's hex.
func show_sighted_army(army: Dictionary) -> void:
	_selection.note_choice_tile(_selected_tile_coords())
	_select_sighted(army.duplicate(true))
	emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_ARMY, ArmyTree.occupant_key(army))
	emit_signal("subject_changed")

## A new `sighted_armies` list: the lit army follows it, or the card falls back to the land when it left the list.
func refresh_army(sighted: Array) -> void:
	_sighted_cache = sighted
	# My own army row is not in the sighted list; `refresh_own_army` follows it.
	if not _selection.has_army() or _is_own_army(_selection.army()):
		return
	var id := int(_selection.army().get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	var was_force := _selection.army().has(FORCE_MEMBERS_KEY)
	for army in sighted:
		if int((army as Dictionary).get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)) == id:
			_select_sighted((army as Dictionary).duplicate(true), was_force)
			emit_signal("subject_changed")
			return
	select_land_subject()
	emit_signal("subject_changed")

func _is_own_army(army: Dictionary) -> bool:
	return String(army.get("side", "")) == HudArmyVocab.SIDE_OWN

## A new `army` section: the lit own army row follows the units now on its hex, and the card falls back to the land
## when none of my units stand there any more.
func refresh_own_army() -> void:
	if not _selection.has_army() or not _is_own_army(_selection.army()):
		return
	for row in armies_here():
		if String((row as Dictionary)["side"]) == HudArmyVocab.SIDE_OWN:
			_selection.select_army((row as Dictionary).duplicate(true))
			emit_signal("subject_changed")
			return
	select_land_subject()
	emit_signal("subject_changed")

func _selected_tile_coords() -> Vector2i:
	return Vector2i(int(_selection.tile_info().get("x", -1)), int(_selection.tile_info().get("y", -1)))

## Auto-select the subject whose drawer opens on a fresh tile click.
##
## THE RULE IS DELIBERATELY UNCHANGED, PLUS A LAND FALLBACK: first roster unit → else first herd →
## else the land. A hex with no occupants used to hide the Occupants card and leave the Tile card
## showing terrain, which IS "the land is selected" — so the fallback preserves today's behaviour
## rather than introducing a new default. Selecting the land emits `roster_occupant_selected("land",
## …)`, which moves no ring (the hex outline already marks the tile) but CLEARS MapView's occupant
## selection — see `_on_land_row_selected`. The auto-pick emits ONLY `roster_occupant_selected` (never
## `subject_changed`): it runs mid-`render`, so the list/drawer are already about to be drawn.
func _resolve_auto_selected_subject() -> void:
	if not _selection.unit().is_empty() or not _selection.herd().is_empty() or _selection.has_army() \
			or _selection.has_battle():
		return
	# THE DEFAULT ONLY APPLIES WHERE THE PLAYER HAS NOT ALREADY CHOSEN. Both occupant dicts are
	# empty either because this is a fresh hex (auto-select) or because the player picked the LAND
	# row here (honour it) — and only the choice tile can tell the two apart. Without this, the
	# per-snapshot `reapply_selection("tile", …)` re-ran the default every turn and stole a
	# deliberately-chosen land selection back to the first band. A genuinely new hex has different
	# coords, so today's first-band → first-herd → land default is preserved exactly.
	if not _selection.tile_info().is_empty() and _selection.choice_tile() == _selected_tile_coords():
		_selection.set_subject(HudSelectionState.SUBJECT_LAND)
		return
	if not _selection.roster_units().is_empty():
		_selection.select_unit((_selection.roster_units()[0] as Dictionary).duplicate(true))
		emit_signal("roster_occupant_selected", "unit", int(_selection.unit().get("entity", -1)))
	elif armies_here().size() == 1:
		# One unit on the hex and no band: its row is the subject (mine opens the order of battle).
		_select_army_row(armies_here()[0])
		if not _selection.has_army():
			_selection.set_subject(HudSelectionState.SUBJECT_LAND)
	elif not _selection.roster_herds().is_empty():
		_selection.select_herd((_selection.roster_herds()[0] as Dictionary).duplicate(true))
		emit_signal("roster_occupant_selected", "herd", String(_selection.herd().get("id", "")))
	else:
		_selection.set_subject(HudSelectionState.SUBJECT_LAND)

# ---- The subject list ------------------------------------------------------

## Rebuild the subject rows: the LAND first (no group header — it is not one of a group), then a
## `Bands (N)` sub-group and a `Wildlife (N)` sub-group, each a dim uppercase header + one
## selectable row per occupant. The row matching the current selection is styled as selected.
## Re-read the subject rows' counts when the bands or patches land under a card that is already showing: the
## roster's membership key is unchanged so `_rebuild_subject_list` patches the rows in place (the land row's
## count among them), with no node rebuilt.
func refresh_rows() -> void:
	if not _selection.tile_info().is_empty():
		_rebuild_subject_list()

func _rebuild_subject_list() -> void:
	if _subject_list == null:
		return
	var descriptors := _subject_row_descriptors()
	var keys: Array = []
	for descriptor in descriptors:
		keys.append(descriptor["key"])
	_show_list(descriptors.filter(func(row: Dictionary) -> bool:
		return not ["header", "hint"].has(String(row["kind"]))).size() > 1)
	# Membership (the ordered set of row identities + their structural flags) unchanged → patch every
	# row in place, so a per-snapshot restate updates names/sizes/dots/selection without freeing the
	# Buttons (whose `pressed` bindings we keep intact). A band/herd entering or leaving the hex — or a
	# row's own structure changing — moves a key, so the whole list rebuilds.
	if keys == _subject_row_keys and _subject_list.get_child_count() == descriptors.size():
		for i in range(descriptors.size()):
			_update_subject_row(_subject_list.get_child(i), descriptors[i])
		return
	for child in _subject_list.get_children():
		child.queue_free()
	for descriptor in descriptors:
		_subject_list.add_child(_build_subject_row(descriptor))
	_subject_row_keys = keys

## The list of what is on the hex, and its divider, stand only where there is more than one thing to pick.
func _show_list(wanted: bool) -> void:
	var shown := wanted and not _form_only
	_subject_list.visible = shown
	var divider := _subject_list.get_node_or_null("../SubjectDivider") as Control
	if divider != null:
		divider.visible = shown

## The ordered subject-row descriptors: the LAND first, then a `Bands (N)` sub-group and a
## `Wildlife (N)` sub-group, then the unseen-hint. Each carries a stable `key` — the row's identity
## PLUS the structural flags that decide its optional child nodes (a band's activity glyph, a herd's
## staffing meta) — so a key change is exactly the case that must rebuild rather than patch.
func _subject_row_descriptors() -> Array:
	var rows: Array = []
	if not _selection.tile_info().is_empty():
		rows.append({"key": ["land"], "kind": "land"})
	if not _selection.roster_units().is_empty():
		rows.append({"key": ["header", "bands"], "kind": "header",
			"title": "Bands", "count": _selection.roster_units().size()})
		for unit in _selection.roster_units():
			var u: Dictionary = unit
			rows.append({"key": ["band", int(u.get("entity", -1)), HudConst.is_player_unit(u)], "kind": "band", "data": u})
	# One row per people on the hex, under an Armies header whose count is the number of peoples.
	var armies := armies_here()
	if not armies.is_empty():
		rows.append({"key": ["header", "armies"], "kind": "header", "title": HudArmyVocab.ARMIES_HEADER,
			"count": armies.size()})
	for army_row in armies:
		var lit: bool = _selection.has_army() \
			and ArmyTree.occupant_key(_selection.army()) == ArmyTree.occupant_key(army_row)
		rows.append({"key": ["army", army_row["key"], army_row["id"], lit, army_row["name"],
			HudArmyVocab.row_count_text(army_row), army_row["count"]], "kind": "army", "data": army_row, "lit": lit})
	# One row per battle held on the hex, between the armies and the wildlife: the ring's order.
	var battles := battles_here()
	if not battles.is_empty():
		rows.append({"key": ["header", "battles"], "kind": "header", "title": HudSelectionVocab.BATTLES_HEADER,
			"count": battles.size()})
	for battle_row in battles:
		var battle_lit: bool = _selection.has_battle() and int(_selection.battle().get("id", 0)) == int(battle_row["id"])
		rows.append({"key": ["battle", int(battle_row["id"]), String(battle_row["title"]), battle_lit], "kind": "battle",
			"data": battle_row, "lit": battle_lit})
	if not _selection.roster_herds().is_empty():
		rows.append({"key": ["header", "wildlife"], "kind": "header",
			"title": "Wildlife", "count": _selection.roster_herds().size()})
		for herd in _selection.roster_herds():
			var h: Dictionary = herd
			rows.append({"key": ["herd", String(h.get("id", "")), _herd_row_meta(h) != ""], "kind": "herd", "data": h})
	# Reached only when your OWN unit is on a hex you can't see (everything else was redacted): say so,
	# or the lone row would read as "and nothing else is here" — which we cannot know.
	if tile_contents_unseen(_selection.tile_info()) and not (_selection.roster_units().is_empty() and _selection.roster_herds().is_empty()):
		rows.append({"key": ["hint"], "kind": "hint"})
	return rows

## Build the node for one subject-row descriptor.
func _build_subject_row(descriptor: Dictionary) -> Control:
	match String(descriptor["kind"]):
		"land":
			return _build_land_row(_selection.tile_info())
		"header":
			return _roster_group_header(String(descriptor["title"]), int(descriptor["count"]))
		"band":
			return _build_band_row(descriptor["data"])
		"herd":
			return _build_herd_row(descriptor["data"])
		"army":
			return _build_army_row(descriptor["data"], bool(descriptor["lit"]))
		"battle":
			return _build_battle_row(descriptor["data"], bool(descriptor["lit"]))
		_:
			return HudWidgets.alloc_hint_label(HudConst.OCCUPANTS_UNSEEN_OTHERS_HINT)

## Patch one existing subject-row node in place. Headers + the hint are static once membership is
## fixed (their counts are implied by it), so only the three selectable rows carry an updater.
func _update_subject_row(node: Node, descriptor: Dictionary) -> void:
	match String(descriptor["kind"]):
		"land":
			_update_land_row(node as Button, _selection.tile_info())
		"band":
			_update_band_row(node as Button, descriptor["data"])
		"herd":
			_update_herd_row(node as Button, descriptor["data"])

## The LAND row — the same shape as a band/herd row, because the land is the same KIND of thing:
## a subject on this hex you can put workers on.
##
## Label = the BIOME name (more informative than a generic "The land", and it leaves the card title
## as the coordinates). Mark = the tile's food-module icon where it carries one — the SAME icon the
## map marker draws, so a source reads identically in the panel and on the map — and NO SYMBOL where
## it carries none. Dot = the patch's ecology tier, the same vitality vocabulary as the band/herd dots.
func _build_land_row(tile_info: Dictionary) -> Button:
	var selected := _selection.subject() == HudSelectionState.SUBJECT_LAND
	var patch_phase := String(tile_info.get("patch_ecology_phase", "")).strip_edges()
	var dot_color := _ecology_tier_color(patch_phase) if patch_phase != "" else HudStyle.INK_FAINT
	var glyph := _land_row_glyph(tile_info)
	var button := _make_roster_button(selected)
	var row := _make_roster_row(selected, dot_color)
	var terrain_label := LandPanelModel.sentence_case(String(tile_info.get("terrain_label", "Unknown")))
	# The mark is its OWN child ahead of the name, never a prefix fused into it (issue #439): a
	# texture cannot live inside a `Label.text`, and the name label is the row IDENTITY, which
	# must carry the name alone so the meta beside it goes on absorbing the slack.
	var icon := _row_icon(_land_row_sprite(tile_info), glyph, selected)
	row.add_child(icon)
	var name_label := _roster_name_label(terrain_label, selected)
	row.add_child(name_label)
	var meta := _land_row_meta(tile_info)
	var meta_label: Label = null
	if meta != "":
		meta_label = _roster_meta_label(meta)
		row.add_child(meta_label)
	# The staffing MARK, trailing the count exactly as a band row's activity mark trails its size —
	# one column of drawn marks down the whole subject list (issue #249).
	var mark := _roster_activity_mark(_land_row_activity(tile_info))
	row.add_child(mark)
	_hide_nought(meta_label)
	button.add_child(row)
	button.pressed.connect(_on_land_row_selected)
	_store_row_refs(button, row, name_label, meta_label, mark, icon)
	return button

## The land row's meta is never empty (`_land_row_meta` returns `No forage` at minimum), so its label
## always exists — the `_update_land_row` patch relies on that.
func _update_land_row(button: Button, tile_info: Dictionary) -> void:
	var selected := _selection.subject() == HudSelectionState.SUBJECT_LAND
	var patch_phase := String(tile_info.get("patch_ecology_phase", "")).strip_edges()
	_set_row_dot(button, _ecology_tier_color(patch_phase) if patch_phase != "" else HudStyle.INK_FAINT)
	_set_row_icon(button, _land_row_sprite(tile_info), _land_row_glyph(tile_info), selected)
	_set_row_name(button,
		LandPanelModel.sentence_case(String(tile_info.get("terrain_label", "Unknown"))), selected)
	_set_row_meta(button, _land_row_meta(tile_info))
	_hide_nought(button.get_meta("meta_label") if button.has_meta("meta_label") else null)
	_set_row_activity_mark(button, _land_row_activity(tile_info))
	# The count is everyone on the site; the hover says what they are doing.
	button.tooltip_text = forage_site_words(tile_info)

## A row's count says what it counts.
static func _hands(count: int) -> String:
	return HudLandPanelVocab.HAND if count == 1 else HudLandPanelVocab.HANDS

## No bare `0` beside a name: the count is drawn once there is someone to count.
func _hide_nought(label: Variant) -> void:
	if label is Label:
		(label as Label).visible = (label as Label).text \
			!= HudSelectionVocab.LAND_META_WORKERS_FORMAT % [0, _hands(0)]

## The land row's meta, shortest true form: the foragers on this hex · else that the patch is
## unworked · else that there is nothing to gather here.
func _land_row_meta(tile_info: Dictionary) -> String:
	var workers := _forage_workers_on_tile(tile_info)
	# Gated on the module KEY, never on its label: a tile with no module still ships the label
	# `"None"`, which would render as a source called "None" instead of the honest "No forage".
	if workers > 0 or DetailFormat.tile_is_workable(tile_info):
		# An UNWORKED patch states the ZERO — a bare `0` under the row's trailing forage mark —
		# rather than its module label. (The count and the mark are two nodes since issue #249;
		# `HudSelectionVocab.LAND_META_WORKERS_FORMAT` records why.) The row already LEADS with
		# that module's own glyph, so the label restated it — and at dock width the row was the
		# ONE place the name truncated (`Savanna Gras…`) while the drawer's `Forage:` row and the
		# compose sheet's header both printed it whole. The zero form is parallel to the staffed
		# one, so "nobody is working this" reads at a glance instead of needing a comparison.
		return HudSelectionVocab.LAND_META_WORKERS_FORMAT % [workers, _hands(workers)]
	return HudSelectionVocab.LAND_META_NO_FORAGE

## Which ACTIVITY a band row's trailing mark states — the band's own, `""` for a FOREIGN band (we
## cannot see what their people are doing, which is not the same claim as "nothing").
##
## **A PLAYER BAND WITH NO ACTIVITY ON THE WIRE READS AS IDLE, and that is the pre-existing
## behaviour spelled out.** `_activity_glyph` has always fallen back to the idle `·` for an
## unrecognised key, so a blank string already rendered as idle; the mark builder treats `""` as
## *no mark at all* now, so the fallback has to happen HERE or a player band would silently lose its
## dot the moment the field is empty.
func _band_row_activity(unit: Dictionary, is_player: bool) -> String:
	if not is_player:
		return ""
	var activity := String(unit.get("activity", "")).strip_edges()
	return activity if activity != "" else HudSelectionVocab.BAND_ACTIVITY_IDLE

## A band row's leading ART — `StageSprites.for_stage` on the server's `settlement_stage_id`, the SAME
## resolution the map's band token draws (`BandMarkerRenderer._draw_band_token`) and the band/city
## panel header uses, so one band wears one stage mark at every scale. `null` when the stage has no
## bundled art, and the row falls back to the server's emoji below — that miss is load-bearing rather
## than defensive, because `settlement_stage_config.json` is user-editable and a game may define
## stages past the three bundled ones.
##
## **A DETACHED PARTY TAKES NO STAGE ART AT ALL.** The map deliberately refuses a party a settlement
## glyph (`_draw_band_token` returns early on `is_expedition` for its hollow flag disc), because a
## party is not a settlement and must not read as one; the row obeys the same rule and takes the
## mission mark instead: `hud/<mission>.png` here, `_band_row_glyph` only as its fallback.
func _band_row_sprite(unit: Dictionary) -> Texture2D:
	if bool(unit.get("is_expedition", false)):
		return HudSprites.for_mark(HudFormat.expedition_mission_mark(
			String(unit.get("expedition_mission", ""))))
	return StageSprites.for_stage(String(HudFormat.settlement_stage_view(unit)["id"]))

## A band row's leading GLYPH — the server's `settlement_stage_icon` (`⛺ 🛖 🏘️`), or a PARTY's
## mission mark (`HudFormat.expedition_mission_glyph`, the same ⚑/💀/📦 its parties row and its map
## marker wear). It is only ever the FALLBACK: `_row_icon` takes the sprite whenever one resolves, the
## order `_draw_band_token` resolves in — and there the order is load-bearing, since its empty-glyph
## branch returns early and would draw a placeholder square for a sprite-mapped stage whose glyph
## happened to be blank. Nothing short-circuits here, but the two surfaces stay in the same order so
## they cannot drift. A band with no stage on the wire yields `""`, which builds an empty `Label` that
## holds the mark column's width — the zero-mark case the trailing activity slot already documents.
func _band_row_glyph(unit: Dictionary) -> String:
	if bool(unit.get("is_expedition", false)):
		return HudFormat.expedition_mission_glyph(String(unit.get("expedition_mission", "")))
	return String(HudFormat.settlement_stage_view(unit)["icon"])

## Which ACTIVITY the land row's trailing mark states, `""` for none. It is the same predicate
## `_land_row_meta` uses for its count, asked as its own question so the count and the mark can never
## disagree about whether this hex is a source — the pair reads `2 <forage>` or neither half at all.
func _land_row_activity(tile_info: Dictionary) -> String:
	var workers := _forage_workers_on_tile(tile_info)
	if workers > 0 or DetailFormat.tile_is_workable(tile_info):
		return SourceForecast.LABOR_KIND_FORAGE
	return ""

## **EVERYONE THIS FACTION HAS ON THE FORAGE SITE (x, y)** — foragers summed across every player band plus
## the site's builders, counted once (they are the PATCH's, not a band's): `HudWorkVocab.site_crew`, the
## figure the Work row, the sheet and the map badge print. **THE LAND ROW AND THE DRAWER'S FORAGING DOOR
## BOTH READ IT HERE** (`forage_site_crew`), so the two counts cannot disagree, and it reads the LIVE
## patch lookup and the pending-aware crew rather than the card's rendered `tile_info` — a card first
## rendered before the bands and patches arrived would otherwise hold its first (empty) reading.
func forage_site_crew(tile_info: Dictionary) -> int:
	return HudWorkVocab.site_crew(forage_hands(int(tile_info.get("x", -1)), int(tile_info.get("y", -1))),
		forage_builders(tile_info))

func _forage_workers_on_tile(tile_info: Dictionary) -> int:
	return forage_site_crew(tile_info)

## Foragers on (x, y) across every player band, pending-aware (the card is where the player lands back after
## the sheet closes, so a just-sent crew counts).
func forage_hands(x: int, y: int) -> int:
	if x < 0 or y < 0:
		return 0
	var total := 0
	var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() else [_band_labor.player_band()]
	for band_variant in bands:
		if band_variant is Dictionary and not (band_variant as Dictionary).is_empty():
			total += int(_band_labor.effective_forage_workers(band_variant, x, y))
	return total

## The site's builders: the LIVE patch row when the HUD holds one, else the tile's own copy
## (`patch_builders_staffed`, a harness or a card that has no patch lookup).
func forage_builders(tile_info: Dictionary) -> int:
	var patch: Dictionary = _band_labor.forage_patch_lookup().get(
		Vector2i(int(tile_info.get("x", -1)), int(tile_info.get("y", -1))), {})
	if not patch.is_empty():
		return SourceForecast.build_crew_staffed(patch, HudComposeVocab.BARE_FORECAST_PREFIX)
	return SourceForecast.build_crew_staffed(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX)

## The figure's split in words (`1 harvesting · 4 building`), `""` where nobody is on the site.
func forage_site_words(tile_info: Dictionary) -> String:
	return HudWorkVocab.site_crew_words(
		forage_hands(int(tile_info.get("x", -1)), int(tile_info.get("y", -1))),
		forage_builders(tile_info),
		HudFormat.plant_crew_label(tile_info, HudComposeVocab.FORAGE_FORECAST_PREFIX))

## The land row was clicked. It emits `roster_occupant_selected` with the THIRD kind, `"land"` (an
## additive kind on the existing `(kind, id)` contract — no id, so `LAND_SUBJECT_ID`), because
## MapView holds its OWN occupant selection: picking a band there clears the herd, and picking the
## land must clear both. There is still no map ring to move — the hex outline already marks the tile
## and `selected_tile` is untouched — but without this the next snapshot's
## `refresh_selection_payload` keeps answering `kind: "unit"` off the stale `selected_unit_id` and
## restores the band, which made the land unselectable on any occupied hex. `subject_changed` drives
## HudLayer's re-render (close sheet → re-render the panel + drawer).
func _on_land_row_selected() -> void:
	select_land_subject()
	emit_signal("subject_changed")
	emit_signal("roster_occupant_selected", HudSelectionState.SUBJECT_LAND, HudConst.LAND_SUBJECT_ID)

## The LAND is the DELIBERATELY chosen subject on this hex. Public because there are TWO ways to
## choose it: the land row above, and the map's select-then-cycle reaching its LAND stop
## (`MapView.land_selected` → `Main` → `Hud.show_land_selection`). Both must record the choice tile,
## because `_resolve_auto_selected_subject` runs whenever both occupant dicts are empty — which is
## exactly the land state — and would otherwise auto-pick the first band straight back. This is the
## mirror image of the unit/herd path, where a non-empty occupant dict suppresses the auto-pick on
## its own. It emits NO signal: each caller decides what to announce (the row click relays a
## `roster_occupant_selected` so the map follows; the map click is already there).
func select_land_subject() -> void:
	_selection.note_choice_tile(_selected_tile_coords())
	_selection.select_land()

## One unit row: the people's colour as the dot, the unit's name, its warriors. Any change to what it says moves
## the row's key, so the list rebuilds it rather than patching.
func _build_army_row(row_data: Dictionary, lit: bool) -> Button:
	var own: bool = String(row_data["side"]) == HudArmyVocab.SIDE_OWN
	var faction: Variant = HudConst.PLAYER_FACTION_ID if own else row_data["faction"]
	var dot := MapView.faction_color(faction, MapView.BAND_FACTION_FALLBACK_COLOR)
	var button := _make_roster_button(lit)
	button.tooltip_text = HudArmyVocab.army_row_tooltip(row_data, _band_labor.current_turn())
	var row := _make_roster_row(lit, dot)
	# No leader glyph: the symbol set has none that reads as one, so the mark slot stays empty (it holds the column).
	row.add_child(_row_icon(null, "", lit))
	row.add_child(_elastic_name_label(String(row_data["name"]), lit))
	row.add_child(_fixed_count_label(HudArmyVocab.row_count_text(row_data)))
	button.add_child(row)
	var captured: Dictionary = row_data
	button.pressed.connect(func() -> void: _on_army_row_pressed(captured))
	return button

## A COUNT row's name (army, band, herd) is the ELASTIC half: it takes the slack, clips and ends in an
## ellipsis when the row is short, and the full name rides the row's tooltip. The count keeps its width.
func _elastic_name_label(text: String, selected: bool) -> Label:
	var label := _roster_name_label(text, selected)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = true
	# `_FORCE`: the plain mode silently drops the "..." at some narrow widths, leaving a name cut
	# mid-word with no sign it was cut.
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	return label

## A COUNT (soldiers, people, hunters), at its full width and at the row's right end whatever the name takes.
func _fixed_count_label(text: String) -> Label:
	var label := _roster_meta_label(text)
	label.size_flags_horizontal = Control.SIZE_SHRINK_END
	label.clip_text = false
	label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	return label

## One "Battle this turn" row: the battle's title and the link that opens its results panel.
func _build_battle_row(row_data: Dictionary, lit: bool) -> Button:
	var button := _make_roster_button(lit)
	button.set_meta(HudSelectionVocab.BATTLE_ROW_ID_META, int(row_data["id"]))
	button.tooltip_text = HudSelectionVocab.BATTLE_ROW_TOOLTIP
	var row := _make_roster_row(lit, HudStyle.DANGER)
	row.add_child(_row_icon(null, HudSelectionVocab.BATTLE_ROW_GLYPH, lit))
	row.add_child(_elastic_name_label(String(row_data["title"]), lit))
	row.add_child(_fixed_count_label(HudStageVocab.REOPEN_LABEL.trim_suffix(" ▸")))
	button.add_child(row)
	var captured: Dictionary = row_data
	button.pressed.connect(func() -> void: _on_battle_row_pressed(captured))
	return button

func _roster_group_header(title: String, count: int) -> Label:
	var label := Label.new()
	# One of a kind says so by being there.
	label.text = title if count == 1 else "%s (%d)" % [title, count]
	label.add_theme_color_override("font_color", LookStyle.QUIET)
	label.add_theme_font_size_override("font_size", HudSelectionVocab.ROSTER_HEADER_FONT_SIZE)
	return label

## One selectable band row. A Button (row click) hosts a mouse-transparent HBox
## laying out: a selection accent, a vitality dot (BandFoodStatus color for a
## player band, neutral for others), the name, the size, and an activity mark.
func _build_band_row(unit: Dictionary) -> Button:
	var entity_id := int(unit.get("entity", -1))
	var is_player := HudConst.is_player_unit(unit)
	var selected := not _selection.unit().is_empty() and int(_selection.unit().get("entity", -1)) == entity_id
	# Neutral tint for a non-player band's vitality dot (we can't see their larder).
	var dot_color := HudStyle.INK_FAINT
	# **A FOREIGN BAND STATES NO ACTIVITY**, which is a fact about what we can see rather than about
	# what they are doing — `""` here, the same answer an unworked hex gives, so it takes the mark
	# slot's zero-width empty and the column stays aligned.
	var activity := _band_row_activity(unit, is_player)
	if is_player:
		dot_color = BandFoodStatus.color_for_turns(float(unit.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS)))
	var button := _make_roster_button(selected)
	var row := _make_roster_row(selected, dot_color)
	# The STAGE mark, its own child ahead of the name and never fused into it (issue #439) — the same
	# rule the land and herd rows carry, so the three lead with one column of marks (issue #249).
	var icon := _row_icon(_band_row_sprite(unit), _band_row_glyph(unit), selected)
	row.add_child(icon)
	var name_label := _elastic_name_label(_band_row_name(unit), selected)
	row.add_child(name_label)
	var meta_label := _fixed_count_label(str(int(unit.get("size", 0))))
	row.add_child(meta_label)
	var glyph_label := _roster_activity_mark(activity)
	row.add_child(glyph_label)
	# Surface the data-driven settlement-stage label (e.g. "Nomadic band") on hover; omit when
	# the band has no resolved stage (pre-stage / missing snapshot).
	button.tooltip_text = _band_row_tooltip(unit)
	button.add_child(row)
	button.pressed.connect(_on_roster_row_selected.bind("unit", entity_id))
	_store_row_refs(button, row, name_label, meta_label, glyph_label, icon)
	return button

## **A BAND ROW READS `Band, People`** -- ours and theirs alike -- so whose band it is never needs a
## click. The band half is the marker's own display name (`HudFormat.band_name`, stamped as `id`).
func _band_row_name(unit: Dictionary) -> String:
	return HudFormat.band_with_people(String(unit.get("id", "Band")),
		int(unit.get("faction", HudConst.NO_FACTION_ID)))

## Patch a band row in place. `is_player` (hence the trailing glyph's presence) is stable per entity
## and rides the row key, so that label is present here exactly when it was built. The LEADING stage
## mark needs no such flag: every band row carries one, so it is never an optional child, and the one
## thing that does vary — art vs emoji — is a node-kind flip `_set_row_icon` swaps in place.
func _update_band_row(button: Button, unit: Dictionary) -> void:
	var entity_id := int(unit.get("entity", -1))
	var is_player := HudConst.is_player_unit(unit)
	var selected := not _selection.unit().is_empty() and int(_selection.unit().get("entity", -1)) == entity_id
	var dot_color := HudStyle.INK_FAINT
	if is_player:
		dot_color = BandFoodStatus.color_for_turns(float(unit.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS)))
	_set_row_dot(button, dot_color)
	# Through `_set_row_icon`, which SWAPS the node when the art⇄emoji kind flips — a real case here:
	# a band whose stage crosses from a bundled one to a config-defined one changes the mark's node kind,
	# and writing `.text` to a `TextureRect` is a silent no-op.
	_set_row_icon(button, _band_row_sprite(unit), _band_row_glyph(unit), selected)
	_set_row_name(button, _band_row_name(unit), selected)
	_set_row_meta(button, str(int(unit.get("size", 0))))
	_set_row_activity_mark(button, _band_row_activity(unit, is_player))
	button.tooltip_text = _band_row_tooltip(unit)

## A band row's hover: the FULL `Band, People` name (the name is the half that gives, so a narrow
## row may show it trimmed) then the data-driven settlement-stage label when the band has one.
func _band_row_tooltip(unit: Dictionary) -> String:
	var stage_label := String(HudFormat.settlement_stage_view(unit)["label"])
	var full_name := _band_row_name(unit)
	return full_name if stage_label == "" else full_name + "\n" + stage_label

## One selectable wildlife row: an ecology-tier dot, the species glyph + name, and — as the meta —
## the hunters on it. Selecting it drives the drawer + the map ring to the herd.
func _build_herd_row(herd: Dictionary) -> Button:
	var herd_id := String(herd.get("id", ""))
	var selected := not _selection.herd().is_empty() and String(_selection.herd().get("id", "")) == herd_id
	var dot_color := _ecology_tier_color(String(herd.get("ecology_phase", "")))
	var button := _make_roster_button(selected)
	var row := _make_roster_row(selected, dot_color)
	var label := String(herd.get("label", herd.get("id", "Herd")))
	var glyph := FoodIcons.for_herd(label)
	var name_text := String(herd.get("species", label))
	# The SPECIES mark, split out of the name for the same reason the land row's is — and this
	# is the row issue #439 is about: Unicode ships ONE deer, so a Wild Elk, a Wild Reindeer
	# and a Desert Gazelle sharing a hex were three identical 🦌 rows until the art landed.
	var icon := _row_icon(FaunaSprites.for_herd(label), glyph, selected)
	row.add_child(icon)
	var name_label := _elastic_name_label(name_text, selected)
	row.add_child(name_label)
	# The fauna id (`game_fowl_27`) is a DATABASE KEY, not player-facing text: it is the handle the
	# code addresses this herd with (the `pressed` bind below, and every `assign_labor`/`tame`
	# command), so it stays as DATA and never as a rendered label. The row
	# shows the species and, as its meta, how many hunters are on it; the size class reads in the
	# drawer.
	var meta := _herd_row_meta(herd)
	var meta_label: Label = null
	if meta != "":
		meta_label = _fixed_count_label(meta)
		row.add_child(meta_label)
	# The hunters' MARK, on the land row's own footing — see `_roster_activity_mark`.
	var mark := _roster_activity_mark(_herd_row_activity(herd))
	row.add_child(mark)
	button.tooltip_text = _with_site_words(label, _herd_site_words(herd))
	_hide_nought(meta_label)
	button.add_child(row)
	button.pressed.connect(_on_roster_row_selected.bind("herd", herd_id))
	_store_row_refs(button, row, name_label, meta_label, mark, icon)
	return button

## Patch a herd row in place. The meta's presence (huntable-or-staffed) is stable per herd and rides
## the row key, so the meta label is present here exactly when it was built.
func _update_herd_row(button: Button, herd: Dictionary) -> void:
	var herd_id := String(herd.get("id", ""))
	var selected := not _selection.herd().is_empty() and String(_selection.herd().get("id", "")) == herd_id
	_set_row_dot(button, _ecology_tier_color(String(herd.get("ecology_phase", ""))))
	var label := String(herd.get("label", herd.get("id", "Herd")))
	var glyph := FoodIcons.for_herd(label)
	_set_row_icon(button, FaunaSprites.for_herd(label), glyph, selected)
	_set_row_name(button, String(herd.get("species", label)), selected)
	_set_row_meta(button, _herd_row_meta(herd))
	_hide_nought(button.get_meta("meta_label") if button.has_meta("meta_label") else null)
	_set_row_activity_mark(button, _herd_row_activity(herd))
	button.tooltip_text = _with_site_words(label, _herd_site_words(herd))

## The herd row's meta — the deliberate twin of `_land_row_meta`'s rule: a workable source states
## its staffing, anything else states nothing. A huntable herd with nobody on it states the ZERO,
## parallel to the staffed form (and to the land row's own zero), so "nobody is working this" reads
## at a glance. The meta is the COUNT ALONE since issue #249 — the hunt mark is the row's own
## trailing node, not part of this string — and a zero is not drawn (`_hide_nought`). A NON-huntable
## herd is not a source at all, so it earns no meta — exactly as a module-less tile earns no worker
## meta.
## A row's hover with the site's split under its name.
func _with_site_words(label: String, words: String) -> String:
	return label if words == "" else label + "\n" + words

func _herd_row_meta(herd: Dictionary) -> String:
	var herd_id := String(herd.get("id", "")).strip_edges()
	var workers := _herd_site_crew(herd)
	if workers > 0 or bool(herd.get("huntable", false)):
		return HudSelectionVocab.HERD_META_WORKERS_FORMAT % [workers, _hands(workers)]
	return ""

## Which ACTIVITY the herd row's trailing mark states, `""` for none — the deliberate twin of
## `_land_row_activity`, on the same predicate its own meta uses. A NON-huntable herd is not a
## source, so it states no count AND wears no mark.
func _herd_row_activity(herd: Dictionary) -> String:
	var herd_id := String(herd.get("id", "")).strip_edges()
	if _herd_site_crew(herd) > 0 or bool(herd.get("huntable", false)):
		return SourceForecast.LABOR_KIND_HUNT
	return ""

## **EVERYONE ON THE HERD'S SITE**: the hunters/herders plus the builders on its pen or taming
## (`HudWorkVocab.site_crew`), the figure the Work row and the sheet print.
func _herd_site_crew(herd: Dictionary) -> int:
	return HudWorkVocab.site_crew(_hunt_workers_on_herd(String(herd.get("id", "")).strip_edges()),
		_herd_builders(herd))

func _herd_builders(herd: Dictionary) -> int:
	return SourceForecast.build_crew_staffed(herd, HudComposeVocab.BARE_FORECAST_PREFIX)

## The split in words (`3 hunting · 2 building`), `""` where nobody is on the herd.
func _herd_site_words(herd: Dictionary) -> String:
	var noun := HudComposeVocab.HERD_CREW_LABEL \
		if SourceForecast.is_managed_hunt_source(herd, SourceForecast.IMPROVEMENT_NONE) \
		else HudComposeVocab.HUNT_CREW_LABEL
	return HudWorkVocab.site_crew_words(
		_hunt_workers_on_herd(String(herd.get("id", "")).strip_edges()), _herd_builders(herd), noun)

## Hunters this faction has on `herd_id`, summed across every player band's hunt assignment. The row
## states the herd's TOTAL staffing, not one band's share of it — the same rule
## `_forage_workers_on_tile` documents for a hex.
func _hunt_workers_on_herd(herd_id: String) -> int:
	if herd_id == "":
		return 0
	var total := 0
	var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() else [_band_labor.player_band()]
	for band_variant in bands:
		if band_variant is Dictionary and not (band_variant as Dictionary).is_empty():
			total += int(_band_labor.effective_hunt_workers(band_variant, herd_id))
	return total

## A roster row's clickable Button shell: selected rows read as "primary", others
## as "ghost". Toggle_mode is off — selection is driven by a rebuild, not the
## button's own toggle state, so re-clicking the selected row can't un-highlight it.
func _make_roster_button(selected: bool) -> Button:
	var button := Button.new()
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, HudSelectionVocab.ROSTER_ROW_MIN_HEIGHT)
	_dress_row(button)
	return button

## The mouse-transparent HBox overlaying a roster button, anchored to fill it,
## carrying the left selection accent + the vitality/ecology dot.
func _make_roster_row(selected: bool, dot_color: Color) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = HudSelectionVocab.ROSTER_ROW_H_PADDING
	row.offset_right = -HudSelectionVocab.ROSTER_ROW_H_PADDING
	row.add_theme_constant_override("separation", HudSelectionVocab.ROSTER_ROW_SEPARATION)
	var accent := ColorRect.new()
	accent.custom_minimum_size = Vector2(HudSelectionVocab.ROSTER_ACCENT_WIDTH, 0)
	accent.color = Color(0, 0, 0, 0)
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(accent)
	var dot := ColorRect.new()
	dot.custom_minimum_size = Vector2(HudSelectionVocab.ROSTER_DOT_SIZE, HudSelectionVocab.ROSTER_DOT_SIZE)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.color = dot_color
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# The card's rows are their words: no state square, icon or work mark is drawn.
	dot.visible = false
	row.add_child(dot)
	# Stash the accent + dot so an in-place row update can reach them without indexing children.
	row.set_meta("accent", accent)
	row.set_meta("dot", dot)
	return row

## Stash a row's inner widgets on its Button, so `_update_*_row` patches them without positional
## child indexing (whose offsets vary with the optional meta/glyph labels). The accent + dot live on
## the row HBox; the caller passes the labels it built (a null one is simply not stored).
##
## `icon` is the LEADING subject mark (the land row's site art, the herd row's species art) and is a
## `Control` rather than a `Label`, because it is a `TextureRect` whenever the subject has bundled
## art. It is deliberately NOT the same slot as `glyph_label`, which is the band row's TRAILING
## activity mark — a different question in a different place, and folding them would make one meta
## key mean two things.
##
## **`glyph_label` IS A `Control` TOO SINCE ISSUE #249** — it holds bundled art for every activity in
## `HudSelectionVocab.ACTIVITY_MARKS` (forage / hunt / scout / warrior) and a glyph `Label` for
## `idle`, the one activity #249's rule leaves as text permanently, so it crosses the same art⇄glyph
## line the `icon` slot does and is patched by the same node-swapping rule (`_set_row_activity_mark`).
## The name is kept because every `get_meta` reader and both harnesses address it by that key.
func _store_row_refs(button: Button, row: HBoxContainer, name_label: Label, meta_label, glyph_label,
		icon: Control = null) -> void:
	button.set_meta("accent", row.get_meta("accent"))
	button.set_meta("dot", row.get_meta("dot"))
	button.set_meta("name_label", name_label)
	if meta_label != null:
		button.set_meta("meta_label", meta_label)
	if glyph_label != null:
		button.set_meta("glyph_label", glyph_label)
	if icon != null:
		button.set_meta("row_icon", icon)

## A roster row is its words: no box of any kind, and only the keyboard's outline when it is on it.
func _dress_row(button: Button) -> void:
	for item in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
		button.add_theme_stylebox_override(item, StyleBoxEmpty.new())
	button.set_meta(DetailCardLook.OWN_DRESS_META, true)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

func _set_row_dot(button: Button, color: Color) -> void:
	if button.has_meta("dot"):
		(button.get_meta("dot") as ColorRect).color = color

## A roster row's INK, by lit state — the ONE place the pair is decided, so the row's name and its
## leading mark cannot disagree about how bright this row is. Both `_roster_name_label`/`_set_row_name`
## and `_row_icon`/`_set_row_icon` read it; a glyph mark that picked its own colour is exactly the
## drift this exists to make impossible.
func _roster_row_ink(selected: bool) -> Color:
	return LookStyle.INK if selected else LookStyle.QUIET

## The row's leading MARK, built through the ONE shared builder every HUD text surface uses, so a
## roster row and a work row can never render one species two different ways.
##
## The glyph FALLBACK is handed the row's ink. It used to be a prefix inside the name label's own
## text and inherited that label's colour for free; as its own bare `Label` it inherits nothing (this
## client applies no `Theme`), so an un-tinted glyph — a band on a config-defined settlement stage,
## a herd whose species the client ships no art for — rendered stock near-white beside an `INK_DIM`
## name and stopped dimming with the row at all. (The claim was first written against the land row's
## neutral `◈`; that mark is GONE, and the rule outlived it because every emoji fallback owes it.)
## Bundled ART takes no colour — a marker sprite is drawn untinted (`HudWidgets.build_marker_icon`).
func _row_icon(texture: Texture2D, glyph: String, selected: bool) -> Control:
	var icon := HudWidgets.build_marker_icon(texture, glyph,
		HudSelectionVocab.ROSTER_ROW_ICON_BOX, HudSelectionVocab.ROSTER_ROW_ICON_FONT_SIZE,
		_roster_row_ink(selected))
	icon.visible = false
	return icon

## The land row's site art, resolved from the SAME `(module, is_hunt, terrain_id)` triple its emoji
## is — so the two can never disagree about which site this is. `""` module ⇒ no art, and its glyph
## twin below answers `""` on the same test, so the row leads with NO MARK rather than with a symbol
## for the absence of one.
func _land_row_sprite(tile_info: Dictionary) -> Texture2D:
	var module_key := String(tile_info.get("food_module", "")).strip_edges()
	if module_key == "":
		return null
	return SiteSprites.for_site(module_key, false, int(tile_info.get("terrain_id", -1)))

## The land row's site EMOJI — the glyph fallback for a module the client has no art for, and `""`
## for a tile carrying no module at all.
##
## **A MODULE-LESS ROW WEARS NO SYMBOL.** It used to wear a neutral `◈`, which was never a site: it
## was the ABSENCE of one, drawn beside a meta label that already reads `No forage`, so the row stated
## "nothing here" twice and one of the two statements was a mark the player had no way to read. `""`
## still builds a mark NODE — `HudWidgets.build_marker_icon` gives an empty glyph a `Label` at the
## mark box's width — so the slot is reserved and the biome name starts in the same column as a band's
## or a herd's, rather than jumping left on ground that offers nothing.
func _land_row_glyph(tile_info: Dictionary) -> String:
	var module_key := String(tile_info.get("food_module", "")).strip_edges()
	if module_key == "":
		return ""
	return FoodIcons.for_site(module_key, false, int(tile_info.get("terrain_id", -1)))

## Patch a row's leading mark in place — and REPLACE the node when the art⇄emoji kind flips.
##
## THIS IS THE PATCH PATH'S TRAP. The mark is a `TextureRect` when the subject has bundled art and a
## glyph `Label` when it does not, and a row can cross that line between refreshes: a tile gains a
## food module, a herd's label resolves to a species the client has no art for. Setting `.text` on a
## TextureRect is a SILENT no-op, so a kind flip that only updated the old node would leave a stale
## mark beside a freshly patched name — exactly the staleness this whole in-place path exists to
## avoid. Same kind ⇒ patch the one property; different kind ⇒ swap the node at its own index and
## re-stash it, which keeps the row rebuild-free in the common case.
##
## THE GLYPH'S INK IS RE-APPLIED ON THE PATCH PATH, not just at build time: a row's lit state changes
## without the row being rebuilt (that is what this whole path is for), so a mark coloured only in
## `_row_icon` would keep the ink it was BORN with while the name beside it brightened or dimmed.
func _set_row_icon(button: Button, texture: Texture2D, glyph: String, selected: bool) -> void:
	if not button.has_meta("row_icon"):
		return
	var current := button.get_meta("row_icon") as Control
	if current == null or not is_instance_valid(current):
		return
	if texture != null and current is TextureRect:
		(current as TextureRect).texture = texture
		return
	if texture == null and current is Label:
		var label := current as Label
		label.text = glyph
		label.add_theme_color_override("font_color", _roster_row_ink(selected))
		return
	var parent := current.get_parent()
	if parent == null:
		return
	var replacement := _row_icon(texture, glyph, selected)
	parent.add_child(replacement)
	parent.move_child(replacement, current.get_index())
	parent.remove_child(current)
	current.queue_free()
	button.set_meta("row_icon", replacement)

func _set_row_name(button: Button, text: String, selected: bool) -> void:
	if not button.has_meta("name_label"):
		return
	var label := button.get_meta("name_label") as Label
	label.text = text
	label.add_theme_color_override("font_color", _roster_row_ink(selected))

func _set_row_meta(button: Button, text: String) -> void:
	if button.has_meta("meta_label"):
		(button.get_meta("meta_label") as Label).text = text

## The row's IDENTITY at its natural width. On the LAND row it is never truncated: the meta beside it
## absorbs whatever is left (see `_roster_meta_label`). The COUNT rows (army, band, herd) reverse the
## split through `_elastic_name_label`: a count is a number and must never be cut, so the name gives.
func _roster_name_label(text: String, selected: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", _roster_row_ink(selected))
	return label

func _roster_meta_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	# On the LAND row the META is the row's ELASTIC, EXPENDABLE half (a COUNT never is: see
	# `_fixed_count_label`): it claims the slack after the name (hence the
	# right alignment the rows have always read with) and, when the row runs out of width in a 320px
	# dock, it is the meta that gives — ellipsised, not hard-cut, and never the name, which is the
	# row's identity. Free for the short band/herd metas ("120", "1 🏹"); it is the land row's
	# long module label that would otherwise push past the card's edge, and that label also reads in
	# full in the drawer.
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS_FORCE
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_color_override("font_color", LookStyle.QUIET)
	return label

## A row's TRAILING ACTIVITY MARK — bundled art where the activity has any (issue #249), its
## `ACTIVITY_GLYPHS` glyph where it does not, and NOTHING where the row states no activity at all.
##
## **ALL THREE ROW KINDS SHARE IT, and that is the point of routing them here.** The band row's mark
## says what those people are doing; the land row's and the herd row's say what is being done to that
## source (`2 <forage>`, `1 <hunt>`) — different sentences, but one column down the roster, so a
## drawn mark on a band row beside an emoji on the hex under it is exactly the split this migration
## exists to close. It is built through `HudWidgets.build_marker_icon`, the same builder the row's
## LEADING subject mark uses, so the two marks on one row cannot be drawn at two weights.
##
## **THE GLYPH BRANCH KEEPS ITS INK AND THE ART BRANCH TAKES NONE**, which is that builder's own
## rule: a bare `Label` inherits nothing (this client applies no `Theme`), so the glyph is handed the
## dim/faint colour it has always had, while the art is drawn untinted — it is authored in two flat
## pale tones whose fill IS the silhouette, and a tint flattens them into one.
##
## **AN EMPTY ACTIVITY STILL GETS A NODE, at a zero box so it costs the row no width.** The LAND row
## (key `["land"]`) can BECOME a gathering site between restates and is PATCHED rather than rebuilt
## across that flip — so a slot created only where a mark was wanted could never be filled in later.
## The zero-width empty `Label` is what lets `_set_row_activity_mark` swap art into it.
##
## **THE HERD ROW IS NOT THE SAME CASE: its huntability rides its ROW KEY** — `_subject_row_descriptors`
## keys a herd `["herd", id, _herd_row_meta(h) != ""]` — so a herd that becomes huntable changes key
## and the list REBUILDS that row (`_update_herd_row` states the same thing from the patch side).
## ⛔ A future change must not drop that flag from the key on the grounds that the mark can be patched
## in: it can, but the COUNT cannot. `meta_label` is stashed only when the meta existed at build
## time, so a newly-huntable herd would draw the hunt mark with no number beside it.
func _roster_activity_mark(activity: String) -> Control:
	var mark := _activity_mark_node(activity)
	mark.visible = false
	return mark

func _activity_mark_node(activity: String) -> Control:
	var key := activity.strip_edges().to_lower()
	if key == "":
		return HudWidgets.build_marker_icon(null, "", 0.0,
			HudSelectionVocab.ACTIVITY_MARK_FONT_SIZE)
	return HudWidgets.build_marker_icon(
		HudSprites.for_mark(String(HudSelectionVocab.ACTIVITY_MARKS.get(key, ""))),
		_activity_glyph(key),
		HudSelectionVocab.ACTIVITY_MARK_BOX, HudSelectionVocab.ACTIVITY_MARK_FONT_SIZE,
		_activity_mark_ink(key))

## The glyph fallback's ink: faint while the band is idle, dim otherwise — the pair this mark has
## always worn, decided in one place so the build and the patch paths cannot disagree.
func _activity_mark_ink(activity: String) -> Color:
	return LookStyle.OFF if activity == HudSelectionVocab.BAND_ACTIVITY_IDLE else LookStyle.QUIET

## Patch a row's activity mark in place — and REPLACE the node when the art⇄glyph kind flips.
##
## **THIS IS `_set_row_icon`'S TRAP, ONE SLOT OVER, and a row crosses the line by doing its job**:
## the mark is a `TextureRect` while a band forages and a glyph `Label` the turn its crew goes IDLE
## — and it is an empty `Label` on a hex nobody can gather from until the moment somebody can.
## Writing `.text` to a `TextureRect` is a SILENT no-op, so a patch that only wrote to the existing
## node would leave a foraging sprig beside a band with nobody working, which is the exact staleness
## this whole in-place path exists to avoid. Same kind ⇒ patch the properties; different kind ⇒ swap
## the node at its own index and re-stash it.
##
## ⛔ **`idle` IS WHY THIS FLIP IS PERMANENT, and it is the anchor the harness asserts on.** It is
## `·`, a tinted symbolic glyph that #249's rule leaves as text for good, so the art⇄glyph line stays
## crossable no matter how much art ships. Anchoring the reasoning on an art-PENDING activity does
## not survive: `warrior` was that anchor until `warrior.png` shipped and joined `ACTIVITY_MARKS`.
func _set_row_activity_mark(button: Button, activity: String) -> void:
	if not button.has_meta("glyph_label"):
		return
	var current := button.get_meta("glyph_label") as Control
	if current == null or not is_instance_valid(current):
		return
	var key := activity.strip_edges().to_lower()
	var texture: Texture2D = null
	if key != "":
		texture = HudSprites.for_mark(String(HudSelectionVocab.ACTIVITY_MARKS.get(key, "")))
	if texture != null and current is TextureRect:
		(current as TextureRect).texture = texture
		return
	if texture == null and current is Label:
		var label := current as Label
		# The box travels with the text: an activity that has gone away must give its width back,
		# or an unstaffed land row keeps a mark-sized hole where its mark used to be.
		label.text = _activity_glyph(key) if key != "" else ""
		label.custom_minimum_size = Vector2(
			HudSelectionVocab.ACTIVITY_MARK_BOX if key != "" else 0.0, 0.0)
		if key != "":
			label.add_theme_color_override("font_color", _activity_mark_ink(key))
		return
	var parent := current.get_parent()
	if parent == null:
		return
	var replacement := _roster_activity_mark(activity)
	parent.add_child(replacement)
	parent.move_child(replacement, current.get_index())
	parent.remove_child(current)
	current.queue_free()
	button.set_meta("glyph_label", replacement)

func _activity_glyph(activity: String) -> String:
	return String(HudSelectionVocab.ACTIVITY_GLYPHS.get(activity.strip_edges().to_lower(), HudSelectionVocab.ACTIVITY_GLYPHS[HudSelectionVocab.BAND_ACTIVITY_IDLE]))

## Shared green/amber/red tier for a herd's ecology phase, matching the band
## food dot so map/roster/drawer agree: thriving→green, stressed→amber,
## collapsing→red. The definition lives on `DetailFormat` beside `ecology_phase_label` /
## `ecology_value_hex` — the harvest-floor chart tints its stock band with the same tier, and a
## second copy is how the roster dot and the chart start disagreeing about one phase.
func _ecology_tier_color(phase: String) -> Color:
	return DetailFormat.ecology_tier_color(phase)

## The selected tile's biome name, stripped ("" when none). Public because the band detail lines take
## it as a PARAMETER rather than holding the selection model (`BandDetailLines` — the morale row's
## "it's the hex you're on" payload is the ONLY thing those producers ever asked the selection for),
## and both their hosts resolve it through here so the read is written once.
func selected_terrain_label() -> String:
	return String(_selection.tile_info().get("terrain_label", "")).strip_edges()

## The roster occupant matching `entity_id`. Public because the band/labor navigation
## (`BandPanelController._select_band_on_map` / `select_expedition`, HudLayer's `_herd_label_for_id`)
## resolves through it.
func find_roster_unit(entity_id: int) -> Dictionary:
	for unit in _selection.roster_units():
		if unit is Dictionary and int((unit as Dictionary).get("entity", -1)) == entity_id:
			return unit
	return {}

func find_roster_herd(herd_id: String) -> Dictionary:
	if herd_id == "":
		return {}
	for herd in _selection.roster_herds():
		if herd is Dictionary and String((herd as Dictionary).get("id", "")) == herd_id:
			return herd
	return {}

## A roster row was clicked: make it the selected occupant (mutate + `subject_changed`), then relay
## `roster_occupant_selected` so the map ring follows.
func _on_roster_row_selected(kind: String, id: Variant) -> void:
	select_roster_occupant(kind, id)
	emit_signal("roster_occupant_selected", kind, id)

## Make `(kind, id)` the lit subject and ask HudLayer to re-render (via `subject_changed`, which closes
## the compose sheet + re-renders the panel + drawer). Public because the band/labor navigation
## (`BandPanelController._select_band_on_map` / `focus_labor_source` / `select_expedition`) selects
## through it — those callers emit `roster_occupant_selected` themselves, so this does not.
func select_roster_occupant(kind: String, id: Variant) -> void:
	_selection.note_choice_tile(_selected_tile_coords())
	if kind == "unit":
		_selection.select_unit(find_roster_unit(int(id)).duplicate(true))
	else:
		_selection.select_herd(find_roster_herd(String(id)).duplicate(true))
	emit_signal("subject_changed")

## Make a player band the lit subject when the selected hex's roster does not list it (a sheet's sending band on another hex than
## the one the map is showing): the drawer mounts a pending verb's sheet for the band it is selecting, and nothing else moves.
func select_unlisted_band(band: Dictionary) -> void:
	_selection.select_unit(band.duplicate(true))
	emit_signal("subject_changed")

# ---- what the land panel reads and presses ---------------------------------------------------------

func chip_descriptors(tile_info: Dictionary) -> Array:
	return _tile_chip_descriptors(tile_info)

## `{people, link}` for the other peoples with a place on `hex`.
func peoples_on(hex: Vector2i) -> Array:
	return _peoples_on_hex.call(hex) if _peoples_on_hex.is_valid() else []

func press_people(people: int, hex: Vector2i) -> void:
	people_mark_pressed.emit(people, hex)

func herd_site_crew(herd: Dictionary) -> int:
	return _herd_site_crew(herd)

## Of the hands on a herd, the ones hunting or herding it (the rest build).
func herd_site_hunters(herd: Dictionary) -> int:
	return _hunt_workers_on_herd(String(herd.get("id", "")).strip_edges())

func herd_site_words(herd: Dictionary) -> String:
	return _herd_site_words(herd)

## A name on the panel's heading line was pressed: exactly what that subject's row does.
func choose_name(kind: String, payload: Variant) -> void:
	match kind:
		"unit", "herd":
			_on_roster_row_selected(kind, payload)
		"land":
			_on_land_row_selected()
		"army":
			_on_army_row_pressed(payload)
		"battle":
			_on_battle_row_pressed(payload)
		"force_unit":
			open_force_unit(int(payload))
