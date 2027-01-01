class_name SelectionCardController
extends RefCounted

## **What is picked on a hex**: the roster of bands and herds there, the armies and battles, the fresh-hex
## auto-select, the presses on a name, and the facts about the hex the bottom panel reads off it.
##
## HudLayer holds one as `_selectioncard`, hands it the two shared `RefCounted` state models (the SAME
## `HudSelectionState` / `HudBandLaborState` instances), and relays its `roster_occupant_selected` onto the
## HudLayer signal Main connects to.
##
## A press changes the picked subject: this mutates `_selection` and emits `subject_changed`, and HudLayer
## re-renders. The auto-pick emits only `roster_occupant_selected` (it is already mid-render).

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
# The SAME instances HudLayer holds — pure data, no scene refs. This controller reads + mutates them.
var _selection: HudSelectionState = null
var _band_labor: HudBandLaborState = null
## The armies on a hex: `Callable(x, y) -> Array` of `ArmyTree.armies_on_tile` rows (one per people), set by the HUD (this controller
## holds neither the army section nor the order of battle).
## The latest sighted set, which a force is gathered from (`refresh_army` keeps it).
var _sighted_cache: Array = []
var _units_provider: Callable = Callable()
## The battles held on a hex: `Callable(x, y) -> [{id, title}]` (`BattleController.battles_on_tile`), set by the HUD.
var _battles_provider: Callable = Callable()

func _init(selection: HudSelectionState, band_labor: HudBandLaborState) -> void:
	_selection = selection
	_band_labor = band_labor

## Assemble the hex's roster and auto-select the fresh-hex subject. Driven from `Hud._render_selection_panel`.
func render(tile_info: Dictionary) -> void:
	_assemble_roster(tile_info)
	_resolve_auto_selected_subject()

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

## **WHO ELSE WORKS HERE** (#844): the name of each other people with a place on this hex, on the title line, in that people's
## colour beside a small hex outline. Where the place is a shared site (or we are hostile with them) the name is a link that opens
## the "Shared sites" screen on that place; otherwise it is a plain label.
signal people_mark_pressed(people: int, hex: Vector2i)

## `(hex: Vector2i) -> Array` of `{people, link}` for the peoples (not us) with a place there; set by the HUD.
var _peoples_on_hex: Callable = Callable()

func set_peoples_on_hex(provider: Callable) -> void:
	_peoples_on_hex = provider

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

# ---- The facts said of the ground -------------------------------------------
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
## is read as a whole force in place of the single unit. Absent for a lone unit or once a unit row of the force was opened.
const FORCE_MEMBERS_KEY := "force_members"

## Light a sighted entry: as its whole force when two or more in-sight army units of its people stand on its hex, else as
## itself.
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

## A unit row of a force: pick that unit alone.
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

## **EVERYONE THIS FACTION HAS ON THE FORAGE SITE (x, y)** — foragers summed across every player band plus
## the site's builders, counted once (they are the PATCH's, not a band's): `HudWorkVocab.site_crew`, the
## figure the Work row, the sheet and the map badge print. **THE LAND ROW AND THE DRAWER'S FORAGING DOOR
## BOTH READ IT HERE** (`forage_site_crew`), so the two counts cannot disagree, and it reads the LIVE
## patch lookup and the pending-aware crew rather than the card's rendered `tile_info` — a card first
## rendered before the bands and patches arrived would otherwise hold its first (empty) reading.
func forage_site_crew(tile_info: Dictionary) -> int:
	return HudWorkVocab.site_crew(forage_hands(int(tile_info.get("x", -1)), int(tile_info.get("y", -1))),
		forage_builders(tile_info))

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
## `forage_site_crew` documents for a hex.
func _hunt_workers_on_herd(herd_id: String) -> int:
	if herd_id == "":
		return 0
	var total := 0
	var bands: Array = _band_labor.player_bands() if not _band_labor.player_bands().is_empty() else [_band_labor.player_band()]
	for band_variant in bands:
		if band_variant is Dictionary and not (band_variant as Dictionary).is_empty():
			total += int(_band_labor.effective_hunt_workers(band_variant, herd_id))
	return total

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
