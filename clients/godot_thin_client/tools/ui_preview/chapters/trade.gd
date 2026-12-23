extends RefCounted

## THE SHIPMENT — the cargo picker and a trade party in flight (arc #527, issue #517).
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.
##
## **THE TWO HALVES ANSWER DIFFERENT QUESTIONS, so both are here.** The SHEET and its destination
## pick read the `connections` section (the band page's Peoples tab is the other
## reader, rendered near the end of this chapter), and their
## whole point is what they refuse: a parked tie cannot be picked, a remembered position is worded as
## remembered, and the mass meter moves before the server ever sees a manifest. The PARTY is the readout on the other side of
## the send, whose rows are its own — no quarry, no floor, no delivery ETA.
##
## It ends by releasing the panel and handing the reference band back, so a chapter appended after it
## starts where every other one does.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 180

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")

## The shared pointer-input layer — the cargo row's controls below go through the engine's real
## dispatch, the `production_overlay` gesture probe's convention.
const InputProbe := preload("res://tools/ui_preview/input_probe.gd")

## `Main`'s reservation rules, borrowed rather than restated — the `production_overlay` convention.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

## **THE CLIENT'S ONE DEFINITION OF "THE PLAYER IS TYPING"**, asked here about the cargo field
## exactly as `KeyboardArbiter` asks it (issue #620). It is the predicate that decides whether the
## POLLED gameplay keys may act, so a cargo control it does not recognise means WASD pans the map
## while a number is being typed into it — the failure this chapter checks for by name.
const TextEntryFocus := preload("res://src/scripts/TextEntryFocus.gd")

const BAND_PANEL_RESERVER := &"band_panel"

## The `ui_preview` harness node: the HUD under test, plus `_settle` / `_save` / `_assert_hud`.
var h


## The SENDING band and the two bands it holds ties with — their own entities, so the states below
## cannot be confused with the reference band the rest of the run uses. `BandFx.with_band_id` derives
## each `band_id` from the entity with a fixed offset, which is what keeps a payload that sent the
## ENTITY distinguishable from one that sent the handle.
const SHIPPER_ENTITY := 981
const NEIGHBOUR_ENTITY := 982
const PARKED_ENTITY := 983

## The trade party in flight — an expedition cohort, so it must not collide with a band entity.
const TRADE_PARTY_ENTITY := 7181

## **THE TWO SHIPMENT-MASS TERMS, AS THE SIM PUBLISHES THEM.** The cap is the party's `carryCapacity`,
## resolved by the carrier model (the shipped porter lift is 12 per worker; this fixture states a round
## 10), and a material unit costs ITS OWN catalogue `carry_weight` of pack space (`materials.json`,
## #1074), so a 4-worker party carries 40 here and one hide costs 1, one bone 1.5, one wood 2.4. The
## carry is the sim's RESOLVED per-worker number rather than a config lever (issue #626) — a fixture
## states it for the same reason the sheet multiplies it and asks nothing else about it. Stated here
## rather than borrowed from the hunt lever, which is a DIFFERENT pack: a fixture that reused it
## would render a cap `send_trade_expedition` refuses.
const TRADE_PER_WORKER_CARRY := 10.0
## The shipped per-material weights this chapter's fixtures publish as the catalogue's `carry_weight`.
const HIDE_CARRY_WEIGHT := 1.0
const BONE_CARRY_WEIGHT := 1.5
const FIBRE_CARRY_WEIGHT := 0.4
const WOOD_CARRY_WEIGHT := 2.4
const STONE_CARRY_WEIGHT := 3.0

## **THE THIRD MASS LEVER** (issue #590) - what one unit of HAY costs in pack space. Deliberately not
## 1.0 and not the material weight either: a bale priced at either would make the three-term mass
## expression indistinguishable from a two-term one that lumped hay in with food, so a client that
## dropped the fodder term would still pass every number below.
const TRADE_FODDER_CARRY_WEIGHT := 0.5

## The party the picker is driven to, and therefore the cap the meter is drawn against (4 × 10 = 40).
const TRADE_PARTY_WORKERS := 4

## …and the party the over-cap state falls back to: one worker carries 10, which the same 20-mass
## manifest cannot fit into. The refusal is the CLIENT's courtesy — the server's own is unchanged and
## remains the authority — so the state exists to show the player never has to meet it.
const OVER_CAP_PARTY_WORKERS := 1


## A full tie and a PARKED one. Zero is not "no tie" — it is the tie at rest, "we know such a people
## exist and have no current dealings" — and the Trade pick must refuse it.
const TIE_STRENGTH_LIVE := 0.75
const TIE_STRENGTH_PARKED := 0.0

## Where each subject was the last time this band SAW them, and on which turn. A connection grants
## `Discovered` and never `Seen`, so these are remembered positions and the sheet must word them so.
const NEIGHBOUR_LAST_SEEN := Vector2i(63, 21)
const NEIGHBOUR_LAST_SEEN_TURN := 38
## Where the neighbour stands after it walks, for the ring-follows-the-band state — off every other
## fixture tile.
const NEIGHBOUR_MOVED_TO := Vector2i(60, 24)
const PARKED_LAST_SEEN := Vector2i(44, 9)
const PARKED_LAST_SEEN_TURN := 12

## The band's own tile. Far enough from the remembered neighbour that the walk is a real number of
## turns rather than zero, which is what makes the `≈ … out` line appear at all.
const SHIPPER_TILE := Vector2i(71, 18)

## Tiles per turn, echoed per-cohort as the sim does. Without it there is no travel line at all —
## the client quotes no fabricated arrival — so it is what makes the `≈` claim below checkable.
const BAND_MOVE_TILES_PER_TURN := 2.0

## What the shipper holds. The larder is one commodity and so one row; the materials are FOUR PILES —
## two of them `hide` at different ratings, which is the whole reason a manifest row shows its rating.
const SHIPPER_PROVISIONS := 84.0

## …and its HAY, a larder apart. Deliberately a different figure from the provisions above, on the
## coarser scale hay is quoted in, so a sheet that read one store for the other shows it.
const SHIPPER_FODDER := 41.0

## What the player loads: food, plus one pile of hide. `12 + 2 × 4 = 20` of a 40 cap, so the meter is
## half full and the send is live — the state a picker exists to reach.
const LOADED_FOOD := 12.0
const LOADED_HIDE := 4.0

## …and then the HAY, loaded onto the same manifest (issue #590). `0.5 × 6 = 3` more mass, taking the
## meter to 23 of the same 40 cap: still sendable, so the state shows a three-account manifest a
## player can actually dispatch rather than one the cap refuses for an unrelated reason.
const LOADED_FODDER := 6.0

## --- WHAT THE TYPED FIELD IS DRIVEN WITH (issue #620) --------------------------------------------
## An amount that fits both caps, so the field's plain reading is checkable before any clamp is.
## **A TENTH RATHER THAN A WHOLE UNIT, and that is what makes the floor rule testable at all**: it
## leaves the pack's remaining room for the hide row on `7.35`, where flooring and rounding give
## different answers. Every figure in this block is a whole tenth from a whole-unit food amount, and
## a client that rounded would have passed the lot.
const TYPED_FOOD := 8.1

## Text no float can be read out of. The row must keep what it had — **reverting, never zeroing**: a
## player who mistypes has not asked to unload the wagon.
const TYPED_UNPARSEABLE := "eleventy"

## An amount above what the band HOLDS of the bone pile (3.1) and well UNDER the pack headroom there,
## so only the pile can be what clamps it.
const TYPED_OVER_HELD := 9.0

## …and one above the PACK's remaining room for the fair-hide pile while that pile (24.2) still has
## plenty in it, so only the pack can be what clamps that one. **The two cases are deliberately
## opposite** — a single wrong clamp cannot satisfy both.
const TYPED_OVER_CAP := 100.0

## What is typed into a row and then STEPPED from without an Enter in between — the reported defect
## (issue #620 follow-up). Deliberately far from every amount the row has held, so `typed + step`,
## `drawn + step` and `typed` are three different readings.
const TYPED_THEN_STEPPED := 20.0

## How far below a row's ceiling the clamp state starts, as a fraction of one step: **less than a
## whole one**, so the press that follows OVERSHOOTS and the clamp is what decides where it lands. At
## a whole step the press would land exactly on the ceiling and the state would assert nothing.
const STEP_PARTIAL_FRACTION := 0.5

## Zero, typed. The ONE way a row is emptied, since every malformed reading reverts instead.
const TYPED_ZERO := 0.0

## The other two piles this block drives, spelled as the sheet composes their faces — the
## `EXCELLENT_HIDE_ROW` convention, so a reworded row fails here rather than silently matching
## nothing.
const FAIR_HIDE_ROW := "tough: fair · supple: good"
const BONE_ROW := "Bone"
## The hide GOOD's own line — its name, which is the material's id capitalised.
const HIDE_GOOD := "Hide"
## The excellent-hide pile's GRADE line, best of the two.
const EXCELLENT_HIDE_GRADE := "tough: excellent · supple: poor"

## What the in-flight party is carrying, and the pack it fills. The cap is the SHIPMENT lever's
## product (4 × 10), which is what the sim publishes on a trade party's `expeditionCarryCap`.
const PARTY_CARGO_FOOD := 12.0
const PARTY_CARGO_CAP := 40.0

## The two material rows a shipment carries on the wire — `MaterialPayoff`, one per material, NEVER
## summed. A readout that added them would be the retired trade axis under a new name.
const PARTY_CARGO_HIDE := 4.0
const PARTY_CARGO_BONE := 1.2

## The HAY the same party is walking (issue #590) — `expedition_cargo_fodder`, the third account. It
## must show as its OWN term on the `Carrying:` row: a shipment of grain and a shipment of feed are
## different shipments, and a party that folded the two into one figure would be quoting a food
## delivery the destination's larder never receives.
const PARTY_CARGO_FODDER := 6.0

## The band's Food line under a transfer (arc #527). `balance_supply_networks` has moved food between
## neighbouring larders every turn since turn one, so these two terms are not a trade feature: a band
## co-networked with a neighbour has both, and before them the Food line was short by the whole move.
##
## **EACH CROSSES A DIFFERENT KIND OF LINK, because the row names the link and not the direction**
## (issue #548): the arrival came over the automatic `Local exchange`, the departure went down a
## `Trade route` with a party — which is this chapter's own subject. Two kinds rather than two
## directions of one kind is what keeps them TWO rows, since a kind is netted into one.
const TRANSFER_LOCAL_IN := 1.4
const TRANSFER_ROUTE_OUT := 0.5

func run(harness) -> void:
	h = harness
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	# Fan the panel's reservation onto the HUD through `Main`'s own publisher, the `tile_panel`
	# convention — behaviour-neutral on a vertical dock, and routed anyway so a later re-dock cannot
	# leave this harness fanning out by a rule the client stopped using.
	panel.reservation_changed.connect(func(edge: int, size: float) -> void:
		MAIN_SCRIPT.push_hud_strip(h._hud, BAND_PANEL_RESERVER, edge, size,
			MAIN_SCRIPT.band_dock_overlays_hud(edge, size, h._hud, panel)))
	panel.set_dock(SIDE_RIGHT)
	panel.set_active_tab(BandCityPanel.ZONE_PARTIES)
	h._hud.set_band_city_panel(panel)

	# The roster the picker resolves a tie's subject against: a tie carries only ids, so a subject
	# still in the roster is named exactly as the cycler names it and one that is not is named by
	# where it was. Both cases are staged.
	var roster: Array = [_shipper_band(), _neighbour_band()]
	h._hud.update_band_alerts(roster)
	h._hud.update_connections(_connections())
	h._hud.show_unit_selection(_shipper_band())
	await h._settle()
	# **STATE — THE SHIPPER SELECTED, its verb row in the drawer** (issue #529). The Trade verb sits
	# on the tile panel's band drawer beside the other four, and this frame is also where its mark has
	# to DRAW: a mark missing from this client's fallback font renders as an invisible gap rather than
	# as a tofu box, which no assertion catches and only a rendered frame does.
	await h._save("trade_verb_row")
	var trade_btn := _verb_button(HudComposeVocab.VERB_TRADE)
	h._assert_hud("the band drawer's verb row offers Trade", trade_btn != null)
	if trade_btn != null:
		trade_btn.emit_signal("pressed")
	await h._settle()
	# **STATE — THE SHIPMENT SHEET, ON THE SENDER'S OWN DRAWER.** Pressing the verb opens the sheet in
	# the band's drawer with no pick armed: the destination is the LAST step, so the sheet names none.
	await h._save("trade_sheet")
	h._assert_hud("pressing Trade opens the shipment sheet in the sender's drawer",
		_verb_form() != null and String(_verb_form().get_meta(HudWidgets.VERB_FORM_META, ""))
			== HudComposeVocab.COMPOSE_MISSION_TRADE
			and int(h._hud._selection.unit().get("entity", -1)) == SHIPPER_ENTITY)
	h._assert_hud("…with no pick armed yet", not h._hud.is_targeting_active())
	h._assert_hud("…and no destination on it — no band named, no picker",
		not _sheet_text().contains(NEIGHBOUR_DISPLAY_NAME)
			and _find_option_button(_parties_zone()) == null)
	await _assert_opening_sheet()
	await _load_reference_manifest()
	await _assert_best_grade_first()
	await h._save("trade_cargo_loaded")
	# The meter reads the sim's own expression — food + fodder_carry_weight × fodder
	# + Σ(units × each material's catalogue weight, `MaterialDefState.carryWeight`) — against the
	# party's carry capacity (workers × the carrier's lift), composed here from the fixture's side so
	# the two arrive at one number from opposite ends. THIS manifest carries no hay yet, so its middle
	# term is zero; the `trade_cargo_hay` state below is what prices one.
	var expected_mass := LOADED_FOOD + HIDE_CARRY_WEIGHT * LOADED_HIDE
	var expected_cap := float(TRADE_PARTY_WORKERS) * TRADE_PER_WORKER_CARRY
	var meter := Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_MASS_METER_META)
	h._assert_hud("the mass meter exists", meter is Label)
	if meter is Label:
		h._assert_hud("…and states the manifest's mass against the party's pack",
			(meter as Label).text.contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % expected_mass)
				and (meter as Label).text.contains(
					HudCraftingVocab.BATCH_AMOUNT_FORMAT % expected_cap))
	var live_send := Q.find_meta_node(_parties_zone(), HudWidgets.SEND_TRADE_CONFIRM_META)
	# Under the cap the load raises no objection: the only thing the Send still waits for is a band.
	h._assert_hud("a manifest under the cap leaves the Send waiting on the destination alone",
		live_send is Button and (live_send as Button).tooltip_text
			== HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)

	# **THE SEND WAITS FOR A DESTINATION, AND SAYS SO.** Loaded but with no band picked, the Send is
	# greyed with ONE reason — the destination's — on its hover and under it.
	var waiting_send := Q.find_meta_node(_parties_zone(), HudWidgets.SEND_TRADE_CONFIRM_META) as Button
	h._assert_hud("a loaded sheet with no destination cannot be sent, and says why (\"%s\")"
			% (waiting_send.tooltip_text if waiting_send != null else "<none>"),
		waiting_send != null and waiting_send.disabled
			and waiting_send.tooltip_text == HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)
	h._assert_hud("…and the same reason is written under the button",
		_send_reason_text() == HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)
	# **A PARKED-ONLY TIE IS A DESTINATION**: where a band is belongs to the whole people, and tie strength
	# gates nothing here. The band is out of sight, so the ring and the click sit where the tie last saw it.
	var parked_label: String = h._hud._band_labor.host_label_for_id(
		BandFx.FIXTURE_BAND_ID_OFFSET + PARKED_ENTITY)
	h._hud.notify_targeting_click(_tile_info(PARKED_LAST_SEEN))
	await h._settle()
	var parked_to := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("a click on a PARKED-only tie's out-of-sight band sets To = %s" % parked_label,
		parked_to != null and _collect_text(parked_to).contains(parked_label))
	h._hud.close_verb_form()
	await h._settle()

	# **A DENY SHEET CAPTURES NO BAND CLICK.** The band-click capture is the Trade descriptor's alone:
	# under an open Deny sheet a click on a band's hex still selects it. Judged on the REAL descriptor
	# the controller hands MapView, against a real MapView holding the bands.
	var capture_map: MapView = h.MAP_VIEW_SCRIPT.new()
	h.add_child(capture_map)
	capture_map.set_fow_enabled(false)
	capture_map.units = _capture_units()
	var deny_button := _verb_button(HudComposeVocab.VERB_DENY)
	h._assert_hud("the band drawer offers Deny", deny_button != null)
	if deny_button != null:
		deny_button.emit_signal("pressed")
	await h._settle()
	capture_map.set_targeting(h._hud._targeting._current_targeting_info())
	h._assert_hud("(e) with a Deny sheet open, a band's hex is NOT captured",
		h._hud._targeting.is_preselect_on()
			and not capture_map.targeting_click_captures(PARKED_STANDS_AT.x, PARKED_STANDS_AT.y)
			and not capture_map.targeting_click_captures(STRANGER_TILE.x, STRANGER_TILE.y))
	capture_map.set_targeting({})
	h._hud.close_verb_form()
	await h._settle()

	# **STATE — THE DESTINATION PRE-SELECTED ON THE MAP.** While the sheet is open, armed or not, the
	# map rings every band tied LIVE to the sender — the neighbour, never the parked tie — and a click
	# on a ringed band sets the sheet's destination without sending or selecting. The `To` row then
	# states it, with what is REMEMBERED of where it is, and a `✕` to clear it.
	var reopen_for_preselect := _verb_button(HudComposeVocab.VERB_TRADE)
	if reopen_for_preselect != null:
		reopen_for_preselect.emit_signal("pressed")
	await h._settle()
	await _load_reference_manifest()
	var highlight: Array = h._hud._targeting._current_targeting_info().get(
		TargetingController.TARGETING_HIGHLIGHT_TILES_KEY, [])
	# Everything the people knows: the neighbour where it stands, the parked-only band at its last sighting,
	# the visible foreign band with no tie at all, and the live-tie band where it stands (not where its
	# tie filed it) — and neither the sender's hex nor the party's.
	h._hud._band_labor.set_foreign_bands([_stranger_unit(), _live_away_unit()])
	h._hud._targeting.refresh_live_targets()
	highlight = h._hud._targeting._current_targeting_info().get(
		TargetingController.TARGETING_HIGHLIGHT_TILES_KEY, [])
	h._assert_hud("the open sheet rings every band the people knows (%s)" % str(highlight),
		h._hud._targeting.is_preselect_on() and highlight.has(NEIGHBOUR_LAST_SEEN)
			and highlight.has(PARKED_LAST_SEEN) and highlight.has(STRANGER_TILE)
			and highlight.has(LIVE_AWAY_TILE) and not highlight.has(LIVE_AWAY_LAST_SEEN)
			and not highlight.has(SHIPPER_TILE) and not highlight.has(PARTY_TILE))
	h._assert_hud("…and the ring is not targeting — nothing is armed", not h._hud.is_targeting_active())
	# **A CLICK ON ANY KNOWN BAND CHOOSES IT — no refusal path is left.** The parked-only band is now
	# visible where it stands (a foreign population row), and the stranger has no tie anywhere.
	capture_map.set_targeting(h._hud._targeting._current_targeting_info())
	# A refused click is a hint at the cursor now (`TargetingController.show_pick_hint`); "posting nothing"
	# is asserted against it through `no_hint`.
	var no_hint := func() -> bool: return h._hud._targeting.pick_hint_text() == ""
	h._hud._band_labor.set_foreign_bands([_parked_unit(), _stranger_unit(), _live_away_unit()])
	h._hud._targeting.refresh_live_targets()
	capture_map.set_targeting(h._hud._targeting._current_targeting_info())
	h._assert_hud("(a) a parked-tie band is ringed where it STANDS and its hex is captured",
		capture_map.targeting_click_captures(PARKED_STANDS_AT.x, PARKED_STANDS_AT.y)
			and not capture_map.targeting_click_captures(PARKED_LAST_SEEN.x, PARKED_LAST_SEEN.y))
	h._hud.notify_targeting_click(_tile_info_with_units(PARKED_STANDS_AT, [_parked_unit()]))
	await h._settle()
	var parked_visible_to := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("…and the click sets To = %s, posting nothing (%s)" % [PARKED_DISPLAY_NAME, h._hud._targeting.pick_hint_text()],
		parked_visible_to != null and _collect_text(parked_visible_to).contains(PARKED_DISPLAY_NAME)
			and no_hint.call())
	var parked_clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	if parked_clear != null:
		parked_clear.emit_signal("pressed")
	await h._settle()
	h._assert_hud("(b) a visible band with NO tie anywhere is ringed and its hex captured",
		capture_map.targeting_click_captures(STRANGER_TILE.x, STRANGER_TILE.y))
	h._hud.notify_targeting_click(_tile_info_with_units(STRANGER_TILE, [_stranger_unit()]))
	await h._settle()
	var stranger_to := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("…and the click sets To = %s, posting nothing (%s)" % [STRANGER_DISPLAY_NAME, h._hud._targeting.pick_hint_text()],
		stranger_to != null and _collect_text(stranger_to).contains(STRANGER_DISPLAY_NAME) and no_hint.call())
	var stranger_clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	if stranger_clear != null:
		stranger_clear.emit_signal("pressed")
	await h._settle()
	h._assert_hud("…neither choice selected a band or closed the sheet",
		_verb_form() != null and int(h._hud._selection.unit().get("entity", -1)) == SHIPPER_ENTITY)
	h._assert_hud("(d) the sender's own hex is NOT captured",
		not capture_map.targeting_click_captures(SHIPPER_TILE.x, SHIPPER_TILE.y))
	h._hud.notify_targeting_click(_tile_info_with_units(SHIPPER_TILE, [_shipper_unit()]))
	await h._settle()
	h._assert_hud("…and a click on it posts nothing", no_hint.call())
	capture_map.units.append(_party_unit())
	h._assert_hud("a hex holding only the sender's own party is NOT captured",
		not capture_map.targeting_click_captures(PARTY_TILE.x, PARTY_TILE.y))
	h._hud.notify_targeting_click(_tile_info_with_units(PARTY_TILE, [_party_unit()]))
	await h._settle()
	h._assert_hud("…and a click on it posts nothing (%s)" % h._hud._targeting.pick_hint_text(), no_hint.call())
	# A LIVE tie whose band no longer stands where the tie last saw it: clicked where it stands now, it
	# is CHOSEN, not refused as lost touch.
	var live_ties := _connections()
	var away_tie := _tie(LIVE_AWAY_ENTITY, TIE_STRENGTH_LIVE, LIVE_AWAY_LAST_SEEN, NEIGHBOUR_LAST_SEEN_TURN)
	away_tie["subject_name"] = LIVE_AWAY_DISPLAY_NAME
	live_ties.append(away_tie)
	h._hud.update_connections(live_ties)
	await h._settle()
	h._hud.notify_targeting_click(_tile_info_with_units(LIVE_AWAY_TILE, [_live_away_unit()]))
	await h._settle()
	var away_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("a LIVE-tie band clicked where it stands (not its filed hex) sets the destination and posts no note (%s)" % h._hud._targeting.pick_hint_text(),
		away_row != null and _collect_text(away_row).contains(LIVE_AWAY_DISPLAY_NAME) and no_hint.call())
	var away_clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	if away_clear != null:
		away_clear.emit_signal("pressed")
	h._hud.update_connections(_connections())
	await h._settle()
	h._assert_hud("(c) a live-tie band's hex is captured",
		capture_map.targeting_click_captures(NEIGHBOUR_LAST_SEEN.x, NEIGHBOUR_LAST_SEEN.y))
	h._hud.notify_targeting_click(_tile_info_with_units(NEIGHBOUR_LAST_SEEN, [_neighbour_unit()]))
	await h._settle()
	var live_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("…and still chosen as the destination",
		live_row != null and _collect_text(live_row).contains(NEIGHBOUR_DISPLAY_NAME))
	var live_clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	if live_clear != null:
		live_clear.emit_signal("pressed")
	await h._settle()
	await _run_ghost_destination_states(capture_map)
	capture_map.queue_free()

	var preselect_sent: Array[Dictionary] = []
	var record_preselect := func(payload: Dictionary) -> void: preselect_sent.append(payload)
	h._hud.send_trade_expedition_requested.connect(record_preselect)
	h._hud.notify_targeting_click(_tile_info(NEIGHBOUR_LAST_SEEN))
	await h._settle()
	await h._save("trade_sheet_destination")
	var to_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("a click on the ringed band sets the destination — the To row names it",
		to_row != null and _collect_text(to_row).contains(NEIGHBOUR_DISPLAY_NAME))
	# A band in sight stands where it stands: its hover claims no remembered sighting (the ghost state
	# below is where the position is worded as REMEMBERED).
	h._assert_hud("…a band in sight is not worded as remembered",
		not _destination_tooltip().contains(HudComposeVocab.COMPOSE_DESTINATION_REMEMBERED_FORMAT % [
			NEIGHBOUR_LAST_SEEN.x, NEIGHBOUR_LAST_SEEN.y, NEIGHBOUR_LAST_SEEN_TURN]))
	h._assert_hud("…and the walk quoted from it approximate", _destination_tooltip().contains(
		TRADE_APPROXIMATE_MARK))
	h._assert_hud("…sending nothing and moving neither the selection nor the panel",
		preselect_sent.is_empty()
			and int(h._hud._selection.unit().get("entity", -1)) == SHIPPER_ENTITY
			and int(h._hud._band_labor.panel_band().get("entity", -1)) == SHIPPER_ENTITY)
	# **THE `✕` CLEARS IT**, and a second click sets it again.
	var clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	h._assert_hud("the To row carries its ✕", clear != null)
	if clear != null:
		clear.emit_signal("pressed")
	await h._settle()
	h._assert_hud("…which clears the destination",
		Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META) == null)
	h._hud.notify_targeting_click(_tile_info(NEIGHBOUR_LAST_SEEN))
	await h._settle()
	# **WITH A DESTINATION, THE SEND IS THE ORDER** — one shipment to it, no pick, the sheet closed.
	_press_send()
	h._hud.send_trade_expedition_requested.disconnect(record_preselect)
	await h._settle()
	h._assert_hud("the Send with a destination sends ONE shipment to it (%d sent)" % preselect_sent.size(),
		preselect_sent.size() == 1 and int(preselect_sent[0]["destination_band_id"])
			== int(_neighbour_band().get("band_id", -1)))
	if preselect_sent.size() == 1:
		_assert_the_command_is_unchanged(preselect_sent[0])
	h._assert_hud("…arming no pick and closing the sheet",
		not h._hud.is_targeting_active() and _verb_form() == null)

	# **THE RING FOLLOWS THE TIED BAND.** The highlight set is recomputed whenever a snapshot re-ingests
	# the roster (`TargetingController.refresh_live_targets`), so a tied band that walks is ringed —
	# and its click captured and resolved — where it stands NOW. Judged on what MapView is HANDED (the
	# last `targeting_changed`), since that is the set its click capture reads.
	var handed: Array[Dictionary] = []
	var record_handed := func(info: Dictionary) -> void: handed.append(info)
	h._hud._targeting.targeting_changed.connect(record_handed)
	var reopen_for_move := _verb_button(HudComposeVocab.VERB_TRADE)
	if reopen_for_move != null:
		reopen_for_move.emit_signal("pressed")
	await h._settle()
	var moved := _neighbour_band()
	moved["pos"] = [NEIGHBOUR_MOVED_TO.x, NEIGHBOUR_MOVED_TO.y]
	h._hud.update_band_alerts([_shipper_band(), moved])
	await h._settle()
	h._hud._targeting.targeting_changed.disconnect(record_handed)
	var moved_ring: Array = handed.back().get(TargetingController.TARGETING_HIGHLIGHT_TILES_KEY, []) \
		if not handed.is_empty() else []
	h._assert_hud("the tied band walked, and the ring MapView is handed follows it (%s)" % str(moved_ring),
		moved_ring.has(NEIGHBOUR_MOVED_TO) and not moved_ring.has(NEIGHBOUR_LAST_SEEN))
	h._hud.notify_targeting_click(_tile_info(NEIGHBOUR_MOVED_TO))
	await h._settle()
	var moved_to_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("…and a click on its NEW hex pre-selects it",
		moved_to_row != null and _collect_text(moved_to_row).contains(NEIGHBOUR_DISPLAY_NAME))
	h._hud.close_verb_form()
	h._hud.update_band_alerts([_shipper_band(), _neighbour_band()])
	await h._settle()

	# The cargo states below compose on an open sheet: re-open it and load the same manifest.
	var reopen := _verb_button(HudComposeVocab.VERB_TRADE)
	if reopen != null:
		reopen.emit_signal("pressed")
	await h._settle()
	await _load_reference_manifest()

	# **STATE — A BALE ON THE SAME MANIFEST** (issue #590). Hay is the THIRD cargo account: its own
	# row beside the food one, drawn off the band's fodder larder rather than its provisions, and
	# priced into the same pack at a carry weight of its own. The row is loaded through its own `+`
	# for the reason the others are — the clamp and the per-press rerender are what a player uses.
	_load(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL, LOADED_FODDER)
	await h._settle()
	await h._save("trade_cargo_hay")
	# **THE METER TAKES THE HAY TERM**, which is the whole reason the lever is on the wire: the sim
	# weighs `food + fodder_weight × hay + material_weight × Σ materials` and refuses what will not
	# fit, so a meter short of a term clears a load the server then rejects.
	var hay_mass := LOADED_FOOD + TRADE_FODDER_CARRY_WEIGHT * LOADED_FODDER \
		+ HIDE_CARRY_WEIGHT * LOADED_HIDE
	var hay_meter := Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_MASS_METER_META)
	h._assert_hud("the mass meter prices the hay into the pack",
		hay_meter is Label
			and (hay_meter as Label).text.contains(
				HudCraftingVocab.BATCH_AMOUNT_FORMAT % hay_mass))
	# …and the UNDER-PRICED reading is asserted ABSENT, because it is the plausible one: a manifest
	# whose hay term was dropped still shows a mass, a cap and a live send, and every assertion above
	# would pass on it. The number that must not appear is the one the two-term expression gives.
	h._assert_hud("…and never weighs a bale as free",
		hay_meter is Label
			and not (hay_meter as Label).text.contains(
				HudCraftingVocab.BATCH_AMOUNT_FORMAT % expected_mass))
	var hay_send := Q.find_meta_node(_parties_zone(), HudWidgets.SEND_TRADE_CONFIRM_META)
	h._assert_hud("a three-account manifest under the cap raises no objection of its own",
		hay_send is Button and (hay_send as Button).tooltip_text
			== HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION)

	# **STATE — FEWER PORTERS TRIM THE LOAD, BOTTOM UP.** The party shrinks to one worker, so the cap
	# falls to 10 under a 23-mass manifest. The sheet fits it: the LAST good gives back first, so the
	# hide and then the hay go before the food does, and the food stops at exactly the cap.
	_set_party(OVER_CAP_PARTY_WORKERS)
	await h._settle()
	await h._save("trade_cargo_fit_to_pack")
	var small_cap := float(OVER_CAP_PARTY_WORKERS) * TRADE_PER_WORKER_CARRY
	h._assert_hud("a smaller party trims the load to the pack rather than refusing it",
		_meter_text() == HudComposeVocab.TRADE_PACK_CARRIED_FORMAT % [
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % small_cap,
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % small_cap])
	h._assert_hud("…the last goods first — the hide and the hay are given back whole",
		_cargo_field_text(HIDE_GOOD) == _typed(0.0)
			and _cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL) == _typed(0.0))
	h._assert_hud("…and the food, first on the list, keeps what still fits",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(small_cap))
	h._assert_hud("…and the over-cap refusal never appears",
		not _sheet_text().contains(HudComposeVocab.COMPOSE_CARGO_OVER_CAP_REASON))
	# **A FULL PACK GREYS EVERY `+` AND `All`, SAYING SO** — the food's though the band holds 84 of it.
	h._assert_hud("a full pack greys the food's `+`, saying the pack is full",
		_cargo_control_reason(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, HudWidgets.CARGO_CONTROL_PLUS)
			== HudComposeVocab.TRADE_PACK_FULL_REASON)
	h._assert_hud("…and its `All`, the same way",
		_cargo_control_reason(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, HudWidgets.CARGO_CONTROL_MAX)
			== HudComposeVocab.TRADE_PACK_FULL_REASON)
	h._assert_hud("…and the bar draws full",
		bool(_pack_bar_full()))
	h._assert_hud("…while the food's `−` stays live", not _cargo_control_is_disabled(
		HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, HudWidgets.CARGO_CONTROL_MINUS))

	await _run_typed_cargo_states()
	await _render_prototype_scene()

	# **STATE — THE FOOD LINE WITH A TRANSFER IN IT.** Not a trade readout: the supply network moves
	# food between neighbouring larders every turn, so any co-networked band carries these two terms.
	# They are itemized in the BREAKDOWN. The `/turn` headline carries neither the POOLED one nor the
	# shipment — the headline is `DetailFormat.band_net_food`, and the `⇄` rows sit below a divider.
	h._hud._bandpanel.close_verb_form()
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	var transferring := _shipper_band()
	# **A TURN'S OWN FRAME, so every one of these figures carries the same two magnitudes** — which is
	# what the sim publishes there, the per-turn copies being taken off the accumulators immediately
	# before the turn's capture. **The ROWS read the two LINK-KIND terms**; the summed per-turn pair
	# rides along because `DetailFormat.band_has_food_flow` gates the whole readout on it, and the
	# accumulating pair because it is what closes the larder identity — a fixture omitting either
	# would not be the live shape `population_to_dict` decodes.
	transferring["transfer_received"] = TRANSFER_LOCAL_IN
	transferring["transfer_sent"] = TRANSFER_ROUTE_OUT
	transferring["transfer_received_turn"] = TRANSFER_LOCAL_IN
	transferring["transfer_sent_turn"] = TRANSFER_ROUTE_OUT
	transferring[DetailFormat.TRANSFER_LOCAL_RECEIVED_TURN_KEY] = TRANSFER_LOCAL_IN
	transferring[DetailFormat.TRANSFER_ROUTE_SENT_TURN_KEY] = TRANSFER_ROUTE_OUT
	# …and the CROSSINGS behind those two terms (issue #731): the route row states SHIPMENTS, read off
	# the per-cause list, so the launch that sent this food is booked as the shipment it is.
	transferring[HudTradeVocab.CROSSINGS_KEY] = [
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_IN,
			HudTradeVocab.CAUSE_POOLED, TRANSFER_LOCAL_IN),
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_OUT,
			HudTradeVocab.CAUSE_SHIPMENT_OUT, TRANSFER_ROUTE_OUT),
	]
	h._hud.update_band_alerts([transferring, _neighbour_band()])
	h._hud.show_unit_selection(transferring)
	await h._settle()
	await h._save("trade_food_ledger")
	# …and the same Food row OPENED, which is where the two terms are itemized. The headline alone
	# passes on a client that folded the transfer into some other row, so the breakdown is what makes
	# the claim about these two rows rather than about the net.
	_click_food_breakdown()
	await h._settle()
	await h._save("trade_food_transfers")
	var breakdown := _collect_text(h)
	var local_in_row := DetailFormat.food_breakdown_row(TRANSFER_LOCAL_IN,
		DetailFormat.TRANSFER_LABEL_LOCAL)
	var route_out_row := DetailFormat.food_breakdown_row(-TRANSFER_ROUTE_OUT,
		DetailFormat.TRANSFER_LABEL_ROUTE)
	h._assert_hud("the Food breakdown itemizes what arrived over the local exchange (%s)"
		% local_in_row.strip_edges(), breakdown.contains(local_in_row))
	h._assert_hud("…and what left down a trade route, as its own row (%s)"
		% route_out_row.strip_edges(), breakdown.contains(route_out_row))
	_click_food_breakdown()
	await h._settle()

	# **THE COMMAND-REFRESHED FRAME (issue #517), PNG-LESS — the same band, the same two rows, on the
	# frame a dispatched command re-captured.** The sim clears `transferReceived` / `transferSent`
	# straight after the turn's capture reads them and rebuilds a refreshed frame from live
	# components, so on this frame the ACCUMULATING pair is 0 and every per-turn figure — the summed
	# pair and the four link-kind terms alike — is untouched. A breakdown reading the accumulator
	# loses both rows the instant the player does anything, which is what a live game showed on a real
	# 0.56 transfer.
	#
	# **A FRAME CANNOT SAY THIS** — the two states differ only in which field the rows were read from,
	# and the state that is wrong renders no rows at all rather than wrong ones. It is also asserted
	# as a PAIR with the turn frame above: a client reading the per-turn pair passes both, and one
	# reading whichever is non-zero passes both too — which is why the accumulator is zeroed here
	# rather than merely left behind.
	var refreshed := transferring.duplicate(true)
	refreshed["transfer_received"] = 0.0
	refreshed["transfer_sent"] = 0.0
	h._hud.update_band_alerts([refreshed, _neighbour_band()])
	h._hud.show_unit_selection(refreshed)
	await h._settle()
	_click_food_breakdown()
	await h._settle()
	var refreshed_breakdown := _collect_text(h)
	h._assert_hud("a command-refreshed frame still itemizes the local exchange",
		refreshed_breakdown.contains(local_in_row))
	h._assert_hud("…and the trade route, the accumulating pair having been cleared",
		refreshed_breakdown.contains(route_out_row))
	_click_food_breakdown()
	await h._settle()

	await _render_connections_roster(panel, refreshed)

	# **STATE — A TRADE PARTY IN FLIGHT.** Judged on what it does NOT say as much as on what it does:
	# a shipment publishes no floor, no delivery ETA and no trip bound, so none of those rows may
	# appear, and what stands in their place is who it is bound for and what is in the packs.
	h._hud.set_band_city_panel(null)
	h._hud.set_reserved_inset(&"band_panel", SIDE_RIGHT, 0.0)
	panel.queue_free()
	await h.get_tree().process_frame
	# **THE NO-DOCK DRAWER REACHES BOTH NARROW-ONLY ZONES.** With the panel released the band's
	# zones stack flat in `%AllocationPanel`, which has no tabs — so Trade and Peoples follow Parties
	# there, Trade first, in the drawer's own flow.
	h._hud.update_connections(_roster_ties())
	h._hud.show_unit_selection(refreshed)
	await h._settle()
	await h._save("connections_roster_drawer")
	var drawer: Node = h._hud.allocation_panel
	var drawer_trade := drawer.find_child("TradeSection", true, false) if drawer != null else null
	var drawer_peoples := drawer.find_child(HudConnectionsVocab.BLOCK_NAME, true, false) \
		if drawer != null else null
	h._assert_hud("the no-dock drawer carries the Trade section and the Peoples roster",
		drawer_trade != null and drawer_peoples != null)
	h._assert_hud("…the roster after Trade's section, after Parties, with every tie (%d of %d)" % [
		_roster_rows(drawer_peoples).size(), _roster_ties().size()],
		drawer_trade != null and drawer_peoples != null
			and drawer_peoples.get_parent() == drawer_trade.get_parent()
			and drawer_peoples.get_index() > drawer_trade.get_index()
			and _roster_rows(drawer_peoples).size() == _roster_ties().size())
	# The drawer's own scroll carries the roster: scrolled to its end, the roster is in view.
	var drawer_scroll: ScrollContainer = h._hud.subject_scroll
	drawer_scroll.scroll_vertical = int(drawer_scroll.get_v_scroll_bar().max_value)
	await h._settle()
	await h._save("connections_roster_drawer_scrolled")
	h._assert_hud("…and scrolled to its end, the drawer shows the roster", drawer_peoples != null
		and drawer_scroll.get_global_rect().intersects((drawer_peoples as Control).get_global_rect()))
	drawer_scroll.scroll_vertical = 0
	h._hud.update_connections(_connections())
	h._hud.show_unit_selection(_trade_party())
	await h._settle()
	await h._save("trade_party_panel")
	var party_text: String = h._hud.occupant_detail.text
	h._assert_hud("a trade party names its MISSION",
		party_text.contains(HudExpeditionVocab.EXPEDITION_MISSION_LABELS[
			HudExpeditionVocab.EXPEDITION_MISSION_TRADE]))
	# **THE NAME IS THE CLIENT'S, because the sim publishes none.** The fixture's
	# `expeditionDestinationName` is `""` — the live shape — so this row can only read `Band 2` by
	# joining the roster on `expeditionDestinationBand`, which is the whole point of the fallback.
	h._assert_hud("…and who it is bound for, by NAME",
		Readout.detail_excerpt(party_text, BandDetailLines.TRADE_DESTINATION_ROW).contains(
			NEIGHBOUR_DISPLAY_NAME))
	# **THE KEY IS NEVER RENDERED.** `expeditionDestinationBand` is what the command addresses; a
	# player must never see it, and the fixture's id is distinctive enough to find if it leaked.
	h._assert_hud("…never by the id the command addresses",
		not party_text.contains(str(BandFx.FIXTURE_BAND_ID_OFFSET + NEIGHBOUR_ENTITY)))
	# **ONE TERM PER MATERIAL, NEVER SUMMED** — the sum is asserted ABSENT, because a row that added
	# hide to bone would still render two plausible numbers and every other assertion would pass.
	var cargo_row := Readout.detail_excerpt(party_text, BandDetailLines.TRADE_CARGO_ROW)
	h._assert_hud("the shipment's materials are one term per material",
		cargo_row.contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % PARTY_CARGO_HIDE)
			and cargo_row.contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % PARTY_CARGO_BONE))
	h._assert_hud("…and are never summed into one figure",
		not cargo_row.contains(
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % (PARTY_CARGO_HIDE + PARTY_CARGO_BONE)))
	# **THE HAY IS A TERM OF ITS OWN**, in fodder's own one-decimal rendering, and it is named `hay`
	# where the wire says `fodder` — the player's word on the face, the sim's on the wire.
	h._assert_hud("the shipment says it is carrying hay",
		cargo_row.contains("%s %s" % [SourceForecast.format_fodder(PARTY_CARGO_FODDER),
			BandDetailLines.TRADE_CARGO_FODDER_TERM]))
	# …and NEVER added to the food it rides beside. Asserted as an absence for the materials' reason:
	# a row quoting `18.0` would look like a perfectly ordinary shipment, and it would be promising
	# the destination a food delivery its larder is never going to see.
	h._assert_hud("…and never adds its hay to its bread",
		not cargo_row.contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % (
			PARTY_CARGO_FOOD + PARTY_CARGO_FODDER)))
	# **THE FIGURE AGAINST THE CAP IS THE WHOLE PACK'S MASS**, the same expression the compose sheet's
	# meter priced this manifest with (`DetailFormat.shipment_mass`). Composed here from the fixture's
	# own terms, so the row and the meter arrive at one number from opposite ends — a `Carrying:` that
	# put the food alone over the cap rendered a full pack as one-sixth full and every other assertion
	# on this row still passed.
	var expected_party_mass := PARTY_CARGO_FOOD \
		+ TRADE_FODDER_CARRY_WEIGHT * PARTY_CARGO_FODDER \
		+ HIDE_CARRY_WEIGHT * PARTY_CARGO_HIDE + BONE_CARRY_WEIGHT * PARTY_CARGO_BONE
	h._assert_hud("the shipment is weighed as a whole pack, against the pack's own cap",
		cargo_row.contains("%s / %s" % [
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % expected_party_mass,
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % PARTY_CARGO_CAP]))
	# The hunt-only rows must be ABSENT: a shipment carries no floor and no stop to report.
	h._assert_hud("a shipment states no ORDERS row — it carries no floor",
		not party_text.contains(TRADE_ABSENT_ORDERS_KEY))

	# Hand the reference band back, so a chapter appended after this one starts where the rest do.
	h._hud.update_band_alerts([BandFx.band_fixture()])
	h._hud.show_unit_selection(BandFx.band_fixture())
	await h._settle()

## **THE TYPED CARGO FIELD AND ITS `Max`** (issue #620) — six states, and every one of them is about
## a REFUSAL, because the amount a player types is the one input on this sheet the client cannot take
## at its word.
##
## **THE TWO CLAMPS ARE STAGED ON DIFFERENT ROWS, WITH THE CAPS THE OTHER WAY ROUND.** The bone pile
## is small (3.1) against plenty of pack headroom, so only what the band HOLDS can clamp it; the hay
## larder is large (41.0) against a nearly full pack, so only the PACK can clamp that one. A client
## that implemented one cap and called it `row_max` passes exactly one of the two — which is the
## point, since a single wrong clamp looks entirely plausible on either row alone.
##
## Every expectation below is composed from the fixture's own levers through `_fixture_row_max`, so
## the sheet and this chapter arrive at each number from opposite ends. The WRONG answers are
## asserted absent beside the right one wherever a plausible mistake has its own value — the pile
## when the pack should bind, the headroom when the pile should, and the headroom measured with the
## row's OWN load still counted against it, which is what makes `Max` unable to reach the cap.
func _run_typed_cargo_states() -> void:
	# The over-cap state left one worker on the stepper. The pack is the typed field's other cap, so
	# it is settled first, exactly as it is before the manifest is priced anywhere else on this sheet.
	_set_party(TRADE_PARTY_WORKERS)
	await h._settle()
	# The fit gave the hay and the hide back; the typed states are measured against the full manifest.
	_load(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL, LOADED_FODDER)
	await h._settle()
	_load(HIDE_GOOD, LOADED_HIDE)
	await h._settle()
	# The fair-hide pile is typed into on its own GRADE line, so the hide's grades are opened.
	await _open_grades(HIDE_GOOD)

	# **STATE — AN AMOUNT TYPED AND TAKEN.** The plain reading, before any refusal: 8.1 food fits both
	# caps, so what the player typed is what the row carries and what the meter prices.
	_type_cargo(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, _typed(TYPED_FOOD))
	await h._settle()
	await h._save("trade_cargo_typed")
	var typed_mass := _fixture_mass(TYPED_FOOD, LOADED_FODDER, _hide_load(LOADED_HIDE))
	h._assert_hud("a typed amount inside both caps is taken as given",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(TYPED_FOOD))
	h._assert_hud("…and the mass meter re-prices the manifest around it",
		_meter_text().contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % typed_mass))

	# **STATE — TEXT THAT NAMES NO AMOUNT, TWICE, THROUGH BOTH COMMIT PATHS.** Emptied and left
	# (`focus_exited`, the player who selects-all, deletes and clicks away) and then submitted as
	# nonsense (`text_submitted`). Both must put the last committed amount back: **zeroing a row is an
	# explicit act**, and a composed load destroyed by a stray keystroke is the worse failure by far.
	var field := _cargo_field(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	h._assert_hud("the food row offers a typed field to empty", field != null)
	if field != null:
		field.grab_focus()
		# ⛔ **THE KEYBOARD TRAP, ASSERTED BY NAME.** `KeyboardArbiter` suppresses the client's polled
		# gameplay keys only while `TextEntryFocus` recognises the focused control — so a `SpinBox` or
		# a bespoke widget here would leave WASD panning the map on the keystrokes meant for this
		# number, with nothing on screen to say so.
		h._assert_hud("a focused cargo field IS the client's definition of the player typing",
			TextEntryFocus.held_in(h.get_viewport()))
		field.text = ""
		field.release_focus()
		await h._settle()
		h._assert_hud("emptying the field and leaving it puts the last amount back, it does not unload the row",
			_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(TYPED_FOOD))
		h._assert_hud("…and hands the keyboard back on the way out",
			not TextEntryFocus.held_in(h.get_viewport()))
	_type_cargo(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, TYPED_UNPARSEABLE)
	await h._settle()
	await h._save("trade_cargo_typed_invalid")
	h._assert_hud("text naming no amount is refused the same way",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(TYPED_FOOD))
	h._assert_hud("…and the manifest it was typed into is untouched",
		_meter_text().contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % typed_mass))

	# **STATE — CLAMPED BY WHAT THE BAND HOLDS.** 9 of a 3.1 pile, with 10.4 units of pack headroom
	# still under it: only the PILE can be what stops this.
	var bone_headroom := _fixture_headroom(BONE_CARRY_WEIGHT,
		_fixture_mass(TYPED_FOOD, LOADED_FODDER, _hide_load(LOADED_HIDE)))
	_type_cargo(BONE_ROW, _typed(TYPED_OVER_HELD))
	await h._settle()
	await h._save("trade_cargo_typed_held")
	h._assert_hud("an amount above what the band HOLDS is clamped to the pile",
		_cargo_field_text(BONE_ROW) == _typed(SHIPPER_BONE_HELD))
	h._assert_hud("…and not to the pack headroom, which is the larger of the two caps here",
		_cargo_field_text(BONE_ROW) != _typed(_floor_tenth(bone_headroom)))
	# **AND THE ROW'S `Max` GOES DEAD ON THE PILE, not merely on the pack.** The typed clamp above
	# floors its ceiling, and 9 is over the pile either way, so a client whose `row_max` is the
	# headroom alone still lands this row on something plausible — while `Max` stays enabled forever,
	# offering an amount the band does not have and answering the press with nothing.
	h._assert_hud("…and All on a row holding all the band has is disabled, saying that is why",
		_cargo_max_is_disabled_with(BONE_ROW, HudComposeVocab.TRADE_CARGO_ALL_LOADED_REASON))
	var held_clamped_mass := _fixture_mass(TYPED_FOOD, LOADED_FODDER,
		_hide_load(LOADED_HIDE) + BONE_CARRY_WEIGHT * SHIPPER_BONE_HELD)
	h._assert_hud("…and the meter prices the clamped row, not the typed one",
		_meter_text().contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % held_clamped_mass))

	# **STATE — CLAMPED BY THE PACK, ON A CEILING THE TENTH DOES NOT DIVIDE.** 100 of a 24.2 pile with
	# only 7.35 units' worth of pack space left: the caps are the other way round from the state above,
	# so only the PACK can stop this one — **and 7.35 is what makes floor-versus-round visible.** A
	# client that rounded would load 7.4, which is over the cap by a tenth of a unit of hide: the
	# server refuses it and the player never touched anything but this field.
	var hide_headroom := _fixture_headroom(HIDE_CARRY_WEIGHT, held_clamped_mass)
	var hide_room := _fixture_row_max(SHIPPER_FAIR_HIDE_HELD, HIDE_CARRY_WEIGHT,
		held_clamped_mass)
	_type_cargo(FAIR_HIDE_ROW, _typed(TYPED_OVER_CAP))
	await h._settle()
	await h._save("trade_cargo_typed_cap")
	h._assert_hud("an amount the PACK cannot carry is clamped to what still fits",
		_cargo_field_text(FAIR_HIDE_ROW) == _typed(hide_room))
	h._assert_hud("…and not to the pile, which is the larger of the two caps here",
		_cargo_field_text(FAIR_HIDE_ROW) != _typed(SHIPPER_FAIR_HIDE_HELD))
	h._assert_hud("…and the ceiling is FLOORED onto the tenth, never rounded up past the cap",
		_cargo_field_text(FAIR_HIDE_ROW) != _typed(_round_tenth(hide_headroom)))
	h._assert_hud("…and the grade's `+`, at the ceiling the pack set, is disabled saying so",
		_cargo_control_reason(FAIR_HIDE_ROW, HudWidgets.CARGO_CONTROL_PLUS)
			== HudComposeVocab.TRADE_PACK_FULL_REASON)
	var cap_clamped_mass := _fixture_mass(TYPED_FOOD, LOADED_FODDER,
		_hide_load(LOADED_HIDE + hide_room) + BONE_CARRY_WEIGHT * SHIPPER_BONE_HELD)
	h._assert_hud("…and the meter prices the clamped row against the pack it nearly fills",
		_meter_text().contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % cap_clamped_mass))

	# **STATE — `Max` FILLS THE ROW.** The hay is typed back to zero first, which is also the only way
	# a row is emptied at all, and the freed pack space is then handed to the food row by one press.
	_type_cargo(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL, _typed(TYPED_ZERO))
	await h._settle()
	h._assert_hud("a typed zero DOES unload the row — the one act that empties one",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FODDER_LABEL) == _typed(TYPED_ZERO))
	# **THE FOOD ROW'S OWN LOAD IS NOT IN THIS TERM**, because the headroom a row may grow into is
	# measured over the OTHER rows — the whole point of the state below, and a mistake this harness
	# made first, which is what makes the absent-value assertion worth having.
	var others_mass := _fixture_mass(0.0, TYPED_ZERO,
		_hide_load(LOADED_HIDE + hide_room) + BONE_CARRY_WEIGHT * SHIPPER_BONE_HELD)
	var food_room := _fixture_row_max(SHIPPER_PROVISIONS,
		HudComposeVocab.COMPOSE_CARGO_FOOD_CARRY_WEIGHT, others_mass)
	_press_cargo_max(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
	await h._settle()
	await h._save("trade_cargo_max")
	h._assert_hud("Max loads the most of the row the pack can still take",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(food_room))
	h._assert_hud("…measured over the OTHER rows, never against the row's own load",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
			!= _typed(_floor_tenth(_trade_cargo_cap() - others_mass - TYPED_FOOD)))
	h._assert_hud("…and never simply to the whole pile",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) != _typed(SHIPPER_PROVISIONS))
	h._assert_hud("…which takes the manifest back to exactly the pack's cap",
		_meter_text().contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % _trade_cargo_cap()))
	# **THE TWO DEAD `All` STATES, SIDE BY SIDE ON ONE FRAME, EACH SAYING WHICH CAP KILLED IT.** The
	# food row sits at the pack's ceiling; the bone row holds every unit the band has. A single
	# disabled-with-one-message link would satisfy neither claim.
	h._assert_hud("…and the link that did it is now disabled, the pack being full",
		_cargo_max_is_disabled_with(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
			HudComposeVocab.TRADE_PACK_FULL_REASON))
	h._assert_hud("…while All on a row carrying all the band holds says THAT instead",
		_cargo_max_is_disabled_with(BONE_ROW, HudComposeVocab.TRADE_CARGO_ALL_LOADED_REASON))

	# **STATE — A TYPED VALUE THEN A STEPPER PRESS, WITHOUT ENTER IN BETWEEN** (the reported defect).
	# The press is a REAL pointer gesture, because what broke is the ORDER the engine runs things in
	# and no faked `pressed` can see it: a click moves keyboard focus, focus loss commits the field,
	# the commit rebuilds the sheet, and the rebuild frees the very button the click is still inside.
	#
	# **Both faults it stacked are asserted at once.** A stepper that captured its row's amount at
	# BUILD time steps from what the row was drawn with; a stepper whose press is eaten by that
	# rebuild does not step at all. The one right answer is `typed + step`, and it is reachable only by
	# flushing the field first and resolving the amount live.
	_type_cargo(FAIR_HIDE_ROW, _typed(TYPED_ZERO))
	await h._settle()
	var drawn_with := _cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL).to_float()
	_write_cargo_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, _typed(TYPED_THEN_STEPPED))
	await _click_cargo_control(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
		HudWidgets.CARGO_CONTROL_PLUS)
	await h._settle()
	await h._save("trade_cargo_typed_then_stepped")
	h._assert_hud("a `+` after a typed value steps from what was TYPED, not from what was drawn",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
			== _typed(TYPED_THEN_STEPPED + HudComposeVocab.COMPOSE_CARGO_STEP))
	h._assert_hud("…and it is a STEP, not a press eaten by the rebuild the commit triggers",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) != _typed(TYPED_THEN_STEPPED))
	h._assert_hud("…and never from the amount the row was drawn with (%s)" % _typed(drawn_with),
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
			!= _typed(drawn_with + HudComposeVocab.COMPOSE_CARGO_STEP))
	# **THE KEYBOARD STAYS IN THE FIELD ACROSS THE PRESS**, which is what makes the flush deterministic
	# rather than a race: the row's buttons take no focus, so the field is never committed out from
	# under the click, and the rebuilt row takes the caret back.
	h._assert_hud("…and the keyboard is still in the field the player was typing into",
		TextEntryFocus.held_in(h.get_viewport()))

	# …and the same for `−`, which is the other half of the same capture.
	_write_cargo_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, _typed(TYPED_THEN_STEPPED))
	await _click_cargo_control(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
		HudWidgets.CARGO_CONTROL_MINUS)
	await h._settle()
	h._assert_hud("a `−` after a typed value steps down from what was TYPED",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL)
			== _typed(TYPED_THEN_STEPPED - HudComposeVocab.COMPOSE_CARGO_STEP))

	# **STATE — `+` IS BOUNDED BY THE PACK, NOT ONLY BY THE PILE.** The food row is taken to HALF A
	# STEP below its ceiling, so the next press overshoots — and must land ON the ceiling rather than
	# past it. The band still holds 84 throughout, so under the old rule (`amount >= held`) `+` stays
	# live here and a press carries the manifest over the cap the meter above just cleared.
	var pack_room := _fixture_row_max(SHIPPER_PROVISIONS,
		HudComposeVocab.COMPOSE_CARGO_FOOD_CARRY_WEIGHT,
		_fixture_mass(0.0, TYPED_ZERO,
			_hide_load(LOADED_HIDE) + BONE_CARRY_WEIGHT * SHIPPER_BONE_HELD))
	var overshoot := HudComposeVocab.COMPOSE_CARGO_STEP * STEP_PARTIAL_FRACTION
	_type_cargo(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, _typed(pack_room - overshoot))
	await h._settle()
	await _click_cargo_control(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
		HudWidgets.CARGO_CONTROL_PLUS)
	await h._settle()
	await h._save("trade_cargo_step_clamped")
	h._assert_hud("a `+` that would overrun the ceiling clamps to it",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == _typed(pack_room))
	h._assert_hud("…rather than stepping past it, which is what a clamp to the PILE alone allows",
		_cargo_field_text(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) != _typed(
			pack_room - overshoot + HudComposeVocab.COMPOSE_CARGO_STEP))
	h._assert_hud("…leaving the pack full rather than overfull",
		_meter_text() == HudComposeVocab.TRADE_PACK_CARRIED_FORMAT % [
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % _trade_cargo_cap(),
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % _trade_cargo_cap()] and _pack_bar_full())
	h._assert_hud("…and `+` is now dead because the PACK is full, though the band holds far more",
		_cargo_control_is_disabled(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
			HudWidgets.CARGO_CONTROL_PLUS))
	h._assert_hud("…while `−` stays live, the row being nowhere near empty",
		not _cargo_control_is_disabled(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL,
			HudWidgets.CARGO_CONTROL_MINUS))
## The pack this chapter's party carries — workers × the carrier model's lift, the sim's own product
## (`carryCapacity`).
## **A REMEMBERED (GHOST) BAND WITH A LIVE TIE IS RINGED AND CLICKABLE, FOG OR NO FOG.** The subject is
## foreign, so it is in no roster and in no `populations` row: the map draws it as a ghost at the tile
## the tie last saw it, and that tile is by definition not one the viewer can currently see. The ring
## set and the click capture were gated on `_is_tile_visible`, so with fog ON the one band the picker
## can offer from memory was neither ringed nor clickable. The gate belongs to the HERD glow (a herd
## the viewer cannot see is a leak); a live tie's last-seen hex is the viewer's own memory.
##
## The click goes through `MapView.targeting_click_captures` -> `_emit_targeting_click` (the redacted
## `tile_info` the live path emits) -> `notify_targeting_click`, `tile_panel`'s idiom; a window-pixel
## press needs a laid-out grid this harness does not stand up.
const GHOST_ENTITY := 986
const GHOST_TILE := Vector2i(43, 38)
const GHOST_NAME := "Sorrelbank"
const GHOST_STRENGTH := 0.25
const GHOST_LAST_SEEN_TURN := 194
const GHOST_FACTION := 8
const GHOST_GRID := Vector2i(80, 52)

func _ghost_tie() -> Dictionary:
	var tie := _tie(GHOST_ENTITY, GHOST_STRENGTH, GHOST_TILE, GHOST_LAST_SEEN_TURN)
	tie["subject_name"] = GHOST_NAME
	tie["subject_faction"] = GHOST_FACTION
	return tie

func _run_ghost_destination_states(map: MapView) -> void:
	var ties := _connections()
	ties.append(_ghost_tie())
	h._hud.update_connections(ties)
	map.units = []
	map.grid_width = GHOST_GRID.x
	map.grid_height = GHOST_GRID.y
	map.set_connections(ties)
	map.set_fow_enabled(true)
	map.set_current_turn(GHOST_LAST_SEEN_TURN + 1)
	# The sheet is already open (with its manifest) from the click states above; the ghost tie only
	# has to reach it, which `update_connections` has just done.
	await h._settle()
	var info: Dictionary = h._hud._targeting._current_targeting_info()
	map.set_targeting(info)
	var is_ghost := false
	for row in map.remembered_bands():
		if int(row["subject_band_id"]) == BandFx.FIXTURE_BAND_ID_OFFSET + GHOST_ENTITY:
			is_ghost = true
	h._assert_hud("ghost - precondition: the tie's subject is a ghost on a tile the viewer cannot see",
		is_ghost and not map._is_tile_visible(GHOST_TILE.x, GHOST_TILE.y))
	h._assert_hud("ghost - the Trade highlight set rings the live-tie ghost's hex",
		(info.get(TargetingController.TARGETING_HIGHLIGHT_TILES_KEY, []) as Array).has(GHOST_TILE))
	h._assert_hud("ghost - MapView counts that hex as highlighted (the ring draws there)",
		map._annotations.highlighted_at(GHOST_TILE.x, GHOST_TILE.y))
	h._assert_hud("ghost - a click on the ghost's hex is captured, not left to select",
		map.targeting_click_captures(GHOST_TILE.x, GHOST_TILE.y))
	var routed: Array[Dictionary] = []
	var record := func(tile_info: Dictionary) -> void:
		routed.append(tile_info)
		h._hud.notify_targeting_click(tile_info)
	map.targeting_clicked.connect(record)
	map._emit_targeting_click(GHOST_TILE.x, GHOST_TILE.y)
	map.targeting_clicked.disconnect(record)
	await h._settle()
	var to_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("ghost - the click reached the HUD (%d) and set To = %s" % [routed.size(), GHOST_NAME],
		routed.size() == 1 and to_row != null and _collect_text(to_row).contains(GHOST_NAME))
	h._assert_hud("ghost - its position is worded as REMEMBERED on the To row's hover",
		_destination_tooltip().contains(ConnectionsRoster.remembered_line(_ghost_tie(),
			h._hud._band_labor.current_turn())))
	# **OUR DELEGATE STATIONED ON THAT HEX CHANGES NOTHING ABOUT WHAT A CLICK CHOOSES**: the party is not a
	# band, so the hex still resolves to the host.
	var posted_party := _party_unit()
	posted_party["pos"] = [GHOST_TILE.x, GHOST_TILE.y]
	posted_party["faction"] = 0
	posted_party["expedition_mission"] = HudExpeditionVocab.EXPEDITION_MISSION_STATION
	posted_party["expedition_phase"] = HudExpeditionVocab.EXPEDITION_PHASE_STATIONED
	posted_party["expedition_destination_band"] = BandFx.FIXTURE_BAND_ID_OFFSET + GHOST_ENTITY
	h._hud.update_band_alerts([_shipper_band(), _neighbour_band(), posted_party])
	h._assert_hud("ghost - with our party stationed on its hex a click there still resolves to the host",
		h._hud._targeting.trade_destination_at(_shipper_band(), GHOST_TILE.x, GHOST_TILE.y)
			== BandFx.FIXTURE_BAND_ID_OFFSET + GHOST_ENTITY)
	h._hud.update_band_alerts([_shipper_band(), _neighbour_band()])
	await h._save("trade_sheet_ghost_destination")
	var ghost_clear := Q.find_meta_node(_parties_zone(), HudWidgets.FIELD_CLEAR_META) as Button
	if ghost_clear != null:
		ghost_clear.emit_signal("pressed")
	map.set_targeting({})
	map.set_fow_enabled(false)
	map.set_connections([])
	h._hud.update_connections(_connections())
	await h._settle()

func _trade_cargo_cap() -> float:
	return float(TRADE_PARTY_WORKERS) * TRADE_PER_WORKER_CARRY

## The sim's mass expression over this chapter's own levers, composed from the fixture's side so the
## sheet's meter and this chapter meet at one number from opposite ends. Materials arrive as ONE
## pack-space total and are never a readout — the `Carrying:` rule, one screen over.
func _fixture_mass(food: float, fodder: float, material_load: float) -> float:
	return food + fodder * TRADE_FODDER_CARRY_WEIGHT + material_load

## The pack space of `amount` hide — the one material most states load.
func _hide_load(amount: float) -> float:
	return amount * HIDE_CARRY_WEIGHT

## The catalogue every fixture band here is weighed against, at the shipped `materials.json` weights.
func _publish_catalogue() -> void:
	MaterialCarry.set_catalogue([
		{"id": "hide", "carry_weight": HIDE_CARRY_WEIGHT},
		{"id": "bone", "carry_weight": BONE_CARRY_WEIGHT},
		{"id": "fibre", "carry_weight": FIBRE_CARRY_WEIGHT},
		{"id": "wood", "carry_weight": WOOD_CARRY_WEIGHT},
		{"id": "stone", "carry_weight": STONE_CARRY_WEIGHT}])

## How much of one row the PACK alone would still take — the second cap on its own, and therefore
## the answer a client that implemented only that one gives. **RAW, on neither grid**: each caller
## puts it on the one its own claim is about, since the whole point of the hide state below is that
## flooring and rounding this number disagree.
func _fixture_headroom(weight: float, other_mass: float) -> float:
	return maxf((_trade_cargo_cap() - other_mass) / weight, 0.0)

## …and the most one row may still take: **BOTH caps**, the pack headroom measured over the mass of
## the OTHER rows only, floored onto the tenth every composed amount is floored onto.
func _fixture_row_max(held: float, weight: float, other_mass: float) -> float:
	return _floor_tenth(maxf(minf(held, (_trade_cargo_cap() - other_mass) / weight), 0.0))

## …and the ROUNDED answer, which is what a plausible wrong client gives and therefore the value
## asserted ABSENT beside the floored one. It exists only to be a wrong answer.
func _round_tenth(amount: float) -> float:
	var scale: float = pow(10.0, HudComposeVocab.COMPOSE_CARGO_AMOUNT_DECIMALS)
	return roundf(amount * scale) / scale

## FLOOR, never round — the rule the sheet composes every amount by, mirrored here so this chapter
## cannot pass a client that rounds. The grid is the client's own declared precision.
func _floor_tenth(amount: float) -> float:
	var scale: float = pow(10.0, HudComposeVocab.COMPOSE_CARGO_AMOUNT_DECIMALS)
	return floorf(amount * scale) / scale

## An amount as the field spells it, so an assertion compares the string the player reads.
func _typed(amount: float) -> String:
	return HudCraftingVocab.BATCH_AMOUNT_FORMAT % amount

## Type `text` into one cargo row's field and commit it with Enter — `text_submitted`, the signal the
## engine emits for the key, carrying the field's own text.
func _type_cargo(needle: String, text: String) -> void:
	var field := _cargo_field(needle)
	h._assert_hud("the cargo row for %s offers a typed field" % needle, field != null)
	if field == null:
		return
	field.text = text
	field.text_submitted.emit(text)

## Put text in one cargo row's field and **leave it uncommitted** — no Enter, no focus change. The
## keyboard is taken first, because that is the state the reported defect happens in: a player mid-
## edit reaching for the stepper beside the field.
func _write_cargo_text(needle: String, text: String) -> void:
	var field := _cargo_field(needle)
	h._assert_hud("the cargo row for %s offers a field to type into" % needle, field != null)
	if field == null:
		return
	field.grab_focus()
	field.text = text
	# `LineEdit.text =` does not emit `text_changed` (only user edits do), so the harness raises the
	# same signal a keystroke would — otherwise the half-typed text is invisible to everything that
	# tracks it, and the state under test would be one no player can reach.
	field.text_changed.emit(text)

## Click one of a cargo row's controls with a REAL pointer gesture, press and release a frame apart.
## **Not `pressed.emit()`**: the defect this drives is about what the ENGINE does between the press
## and the release — the focus move, the commit it fires and the rebuild that frees the button — and
## a synthesised signal skips every one of those steps.
func _click_cargo_control(needle: String, control: String) -> void:
	var button := _cargo_control(_parties_zone(), needle, control)
	h._assert_hud("the cargo row for %s offers a live %s" % [needle, control],
		button is Button and not (button as Button).disabled)
	if not (button is Button) or (button as Button).disabled:
		return
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(),
		button.get_global_rect().get_center())
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	await h.get_tree().process_frame
	InputProbe.release_left(viewport, point)
	await h.get_tree().process_frame

## Is one of a row's controls greyed out? Answers `true` for a control that is not there at all, so a
## row that stopped rendering one cannot pass as "correctly disabled".
func _cargo_control_is_disabled(needle: String, control: String) -> bool:
	var button := _cargo_control(_parties_zone(), needle, control)
	return not (button is Button) or (button as Button).disabled

## Press one cargo row's `Max`.
func _press_cargo_max(needle: String) -> void:
	var button := _cargo_control(_parties_zone(), needle, HudWidgets.CARGO_CONTROL_MAX)
	h._assert_hud("the cargo row for %s offers a live Max" % needle,
		button != null and not button.disabled)
	if button != null and not button.disabled:
		button.pressed.emit()

## Is one row's `Max` dead for the stated reason? Both halves asserted together: a button disabled
## with the WRONG reason tells the player which cap stopped them, wrongly.
func _cargo_max_is_disabled_with(needle: String, reason: String) -> bool:
	var button := _cargo_control(_parties_zone(), needle, HudWidgets.CARGO_CONTROL_MAX)
	return button != null and button.disabled and button.tooltip_text == reason

func _cargo_field(needle: String) -> LineEdit:
	return _cargo_control(_parties_zone(), needle, HudWidgets.CARGO_CONTROL_FIELD) as LineEdit

func _cargo_field_text(needle: String) -> String:
	var field := _cargo_field(needle)
	return field.text if field != null else ""

## The live mass meter's face.
func _meter_text() -> String:
	var meter := Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_MASS_METER_META)
	return (meter as Label).text if meter is Label else ""

## The `≈` every figure derived from a REMEMBERED position wears. Read off the vocabulary's own format
## rather than typed, so a reworded sentence that dropped the mark fails here.
const TRADE_APPROXIMATE_MARK := "≈"

## The `Orders:` key a shipment must not state. Spelled here because the assertion is an ABSENCE and
## there is no producer to read it from on this path.
const TRADE_ABSENT_ORDERS_KEY := "Orders:"


## What the neighbour is called on EVERY surface, and it is resolved the same way on each: the
## picker, the parties row and the drawer's `Bound for` all join `HudBandLaborState.band_label_for_id`
## onto the band's durable id, so a band cannot be called two things on two screens. **It is the
## cohort's own `name`** since issue #615 — set on `_neighbour_band` and quoted here — not its slot in
## the roster this chapter pushes.
const NEIGHBOUR_DISPLAY_NAME := "Brackwater"

## …and the sending band's, for the same reason. Distinct words, so a readout that named the wrong
## end of the shipment fails rather than looking plausible.
const SHIPPER_DISPLAY_NAME := "Ashfell"

## The selection drawer's allocation host — where the pending verb's sheet is mounted, and so where
## every control this chapter drives lives.
func _parties_zone() -> Node:
	return h._hud.allocation_panel

## The mounted Trade sheet, or `null` when the drawer is showing none.
func _verb_form() -> Control:
	return Q.find_meta_node(h._hud.allocation_panel, HudWidgets.VERB_FORM_META) as Control

## The drawer verb-row button for one verb, found by the meta every verb button carries: their faces
## are art or a glyph, which this chapter would otherwise be asserting its own copy of.
func _verb_button(verb_id: StringName) -> Button:
	return _find_verb_button(h._hud.allocation_panel, verb_id)

func _find_verb_button(root: Node, verb_id: StringName) -> Button:
	if root == null:
		return null
	if root is Button and StringName((root as Button).get_meta(
			HudWidgets.VERB_BUTTON_META, &"")) == verb_id:
		return root as Button
	for child in root.get_children():
		var found := _find_verb_button(child, verb_id)
		if found != null:
			return found
	return null

## The reference manifest the loaded states compose: the party raised through its own stepper first,
## because the party is the CAP's other term, then the food and hide rows loaded through their own `+`
## presses, so the clamp-to-the-pile and the meter are both exercised by the controls a player uses.
func _load_reference_manifest() -> void:
	_set_party(TRADE_PARTY_WORKERS)
	await h._settle()
	_load(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL, LOADED_FOOD)
	await h._settle()
	_load(HIDE_GOOD, LOADED_HIDE)
	await h._settle()

## Press the shipment sheet's send — the REAL button, found by its meta.
func _press_send() -> void:
	var send := Q.find_meta_node(_parties_zone(), HudWidgets.SEND_TRADE_CONFIRM_META) as Button
	h._assert_hud("the shipment sheet carries its send", send != null)
	if send != null:
		send.emit_signal("pressed")

## A map click's `tile_info` for `tile` — all the verb pick reads off one.
## Where the parked tie's band STANDS now — deliberately not `PARKED_LAST_SEEN`, which is where the
## tie remembers it, so a lookup keyed by tile finds nothing.
const PARKED_STANDS_AT := Vector2i(50, 12)
const PARKED_DISPLAY_NAME := "Thornwick"
## A band the sender holds NO tie with, and where it stands.
const STRANGER_ENTITY := 984
const STRANGER_TILE := Vector2i(55, 14)
const STRANGER_DISPLAY_NAME := "Marrowdeep"

## A band with a LIVE tie that stands somewhere other than where the tie last saw it.
const LIVE_AWAY_ENTITY := 985
const LIVE_AWAY_DISPLAY_NAME := "Redmarsh"
const LIVE_AWAY_LAST_SEEN := Vector2i(40, 5)
const LIVE_AWAY_TILE := Vector2i(58, 16)

func _live_away_unit() -> Dictionary:
	return _unit_marker(LIVE_AWAY_ENTITY, LIVE_AWAY_DISPLAY_NAME, LIVE_AWAY_TILE)

## The sender's own expedition party, on a hex the sender does not stand on.
const PARTY_TILE := Vector2i(66, 16)

func _party_unit() -> Dictionary:
	var party := _unit_marker(TRADE_PARTY_ENTITY, "Traders 1", PARTY_TILE)
	party["is_expedition"] = true
	return party

func _unit_marker(entity: int, display_name: String, tile: Vector2i) -> Dictionary:
	return {"entity": entity, "band_id": BandFx.FIXTURE_BAND_ID_OFFSET + entity, "name": display_name,
		"pos": [tile.x, tile.y]}

func _shipper_unit() -> Dictionary:
	return _unit_marker(SHIPPER_ENTITY, SHIPPER_DISPLAY_NAME, SHIPPER_TILE)

func _neighbour_unit() -> Dictionary:
	return _unit_marker(NEIGHBOUR_ENTITY, NEIGHBOUR_DISPLAY_NAME, NEIGHBOUR_LAST_SEEN)

func _parked_unit() -> Dictionary:
	return _unit_marker(PARKED_ENTITY, PARKED_DISPLAY_NAME, PARKED_STANDS_AT)

func _stranger_unit() -> Dictionary:
	return _unit_marker(STRANGER_ENTITY, STRANGER_DISPLAY_NAME, STRANGER_TILE)

## Every band on the capture test's MapView.
func _capture_units() -> Array:
	return [_shipper_unit(), _neighbour_unit(), _parked_unit(), _stranger_unit()]

func _tile_info_with_units(tile: Vector2i, tile_units: Array) -> Dictionary:
	var info := _tile_info(tile)
	info["units"] = tile_units
	return info

func _tile_info(tile: Vector2i) -> Dictionary:
	return {"x": tile.x, "y": tile.y, "visibility_state": "active"}


func _find_option_button(root: Node) -> OptionButton:
	if root == null:
		return null
	if root is OptionButton:
		return root as OptionButton
	for child in root.get_children():
		var found := _find_option_button(child)
		if found != null:
			return found
	return null

## Every word the open sheet renders, so an assertion can be made about the form as a whole rather
## than about whichever Label happened to hold a phrase.
func _sheet_text() -> String:
	return _collect_text(_parties_zone())

func _collect_text(root: Node) -> String:
	var text := ""
	if root is Label:
		text += (root as Label).text + "\n"
	elif root is RichTextLabel:
		text += (root as RichTextLabel).text + "\n"
	elif root is Button:
		text += (root as Button).text + "\n"
	for child in root.get_children():
		text += _collect_text(child)
	return text

## Open (or close) the shipper band's Food breakdown the way a CLICK does — `meta_clicked` on the live
## label carrying the row's own `[url]`, so the bound handler and its anchor run exactly as in the
## game. The key is `DetailFormat.breakdown_key`'s, composed from the band this chapter renders.
func _click_food_breakdown() -> void:
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX \
		+ HudDisclosureVocab.BREAKDOWN_KIND_FOOD + BREAKDOWN_KEY_SEPARATOR + str(SHIPPER_ENTITY)
	# **SEARCHED FROM THE HARNESS ROOT, not from the HUD.** A player band's detail renders into the
	# Band/City panel, which is a sibling CanvasLayer rather than a child of the HUD — a HUD-rooted
	# walk finds nothing and the click silently never happens.
	var label := _find_meta_label(h, meta)
	if label == null:
		_fail_no_disclosure(meta)
		return
	label.meta_clicked.emit(meta)

## What `DetailFormat.breakdown_key` puts between a breakdown's kind and its band entity.
const BREAKDOWN_KEY_SEPARATOR := ":"

func _fail_no_disclosure(meta: String) -> void:
	# **A CLICK THAT NEVER HAPPENED IS A FAILED PRECONDITION, NOT AN ADVISORY** — the assertions that
	# follow are about what the OPEN popover holds, and every one of them passes on a drawer that
	# rendered no disclosure at all.
	h._fail("no detail label offering '%s' — the Food disclosure was never rendered" % meta)

func _find_meta_label(node: Node, meta: String) -> RichTextLabel:
	if node is RichTextLabel and (node as RichTextLabel).text.contains("[url=%s]" % meta):
		return node
	for child in node.get_children():
		var found := _find_meta_label(child, meta)
		if found != null:
			return found
	return null

## Drive the PARTY stepper to `target` through its own −/+ buttons, one press at a time. The stepper
## row carries its live count as meta (`PARTY_STEPPER_COUNT_META`), so the loop reads the control's
## own answer rather than counting presses — a clamp the sheet applies is then visible as a loop that
## stops, instead of being papered over.
func _set_party(target: int) -> void:
	var guard := 0
	while guard < PARTY_STEPPER_MAX_PRESSES:
		var row := _party_stepper_row(_parties_zone())
		if row == null:
			break
		var count := int(row.get_meta(HudWidgets.PARTY_STEPPER_COUNT_META, 0))
		if count == target:
			return
		var index := row.get_child_count() - 1 if count < target else PARTY_STEPPER_MINUS_INDEX
		var step := row.get_child(index)
		if not (step is Button) or (step as Button).disabled:
			break
		(step as Button).emit_signal("pressed")
		guard += 1
	h._assert_hud("the party stepper reached %d" % target,
		_party_stepper_count() == target)

func _party_stepper_count() -> int:
	var row := _party_stepper_row(_parties_zone())
	return int(row.get_meta(HudWidgets.PARTY_STEPPER_COUNT_META, -1)) if row != null else -1

func _party_stepper_row(root: Node) -> HBoxContainer:
	if root is HBoxContainer and (root as HBoxContainer).has_meta(
			HudWidgets.PARTY_STEPPER_COUNT_META):
		return root as HBoxContainer
	for child in root.get_children():
		var found := _party_stepper_row(child)
		if found != null:
			return found
	return null

## Where the `−` sits in a stepper row: right after the key label, which `build_party_stepper_row`
## adds first. The `+` is the LAST child either way.
const PARTY_STEPPER_MINUS_INDEX := 1

## A bound on the stepper loop, so a stepper that never reaches its target ends the chapter with a
## failed assertion instead of spinning the harness. Comfortably above any party this chapter asks
## for and below anything a real band could field.
const PARTY_STEPPER_MAX_PRESSES := 64

## Load `amount` onto the cargo row whose face contains `needle`, through the row's OWN `+` button —
## pressed `amount / step` times, so the clamp-to-the-pile and the per-press rerender are both real.
## The row is found fresh on every press: the sheet is rebuilt each time, so a held reference is a
## freed node.
func _load(needle: String, amount: float) -> void:
	var pressed := 0
	var presses := int(round(amount / HudComposeVocab.COMPOSE_CARGO_STEP))
	while pressed < presses:
		var plus := _cargo_control(_parties_zone(), needle, HudWidgets.CARGO_CONTROL_PLUS)
		if plus == null or plus.disabled:
			break
		plus.emit_signal("pressed")
		pressed += 1
	h._assert_hud("the cargo row for %s took the whole load" % needle, pressed == presses)

## One control of the cargo row whose name label contains `needle`, found by the two metas the row
## carries (`HudWidgets.CARGO_ROW_KEY_META` on the row, `CARGO_CONTROL_META` on each control).
##
## **IT USED TO WALK THE ROW POSITIONALLY** — the `+` was "the last child" — which the typed field and
## its `Max` broke the moment they joined the row (issue #620): the walk found `Max` and pressed it
## believing it was the `+`. A meta is the only handle that survives a control being added.
##
## A line is a good's main line (named for the material) or a grade line under it (named for its
## grade); either is matched on its own Labels, case-insensitively.
func _cargo_control(root: Node, needle: String, control: String) -> Control:
	if root is HBoxContainer and (root as HBoxContainer).has_meta(HudWidgets.CARGO_ROW_KEY_META) \
			and _line_names(root, needle):
		for child in root.get_children():
			if child is Control and String((child as Control).get_meta(
					HudWidgets.CARGO_CONTROL_META, "")) == control:
				return child as Control
	for child in root.get_children():
		var found := _cargo_control(child, needle, control)
		if found != null:
			return found
	return null

## Does a cargo line carry a Label naming `needle`? Its controls are not searched.
func _line_names(root: Node, needle: String) -> bool:
	for child in root.get_children():
		if child is Label and (child as Label).text.findn(needle) >= 0:
			return true
		if not (child is Button) and not (child is LineEdit) and _line_names(child, needle):
			return true
	return false

## The hover reason one control of a line carries, `""` for a live or missing one.
func _cargo_control_reason(needle: String, control: String) -> String:
	var node := _cargo_control(_parties_zone(), needle, control)
	return (node as Control).tooltip_text if node is Control and node is BaseButton \
		and (node as BaseButton).disabled else ""

## Is the pack bar drawn full?
func _pack_bar_full() -> bool:
	var bar := Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_PACK_BAR_META)
	return bar != null and bool(bar.get_meta(BandPanelController.TRADE_PACK_BAR_META, false))

## The reason line under a greyed Send, `""` when there is none.
func _send_reason_text() -> String:
	var why := Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_SEND_REASON_META)
	return (why as Label).text if why is Label else ""

## The picked `To` row's value hover — where the remembered sighting and its walk ride.
func _destination_tooltip() -> String:
	var row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	if row == null or row.get_child_count() == 0:
		return ""
	for child in row.get_children():
		if child is Label and (child as Label).tooltip_text != "":
			return (child as Label).tooltip_text
	return ""

## Open one good's grades with a REAL pointer gesture on its disclosure, and settle.
func _open_grades(good_needle: String) -> void:
	var toggle := _grades_toggle(good_needle)
	h._assert_hud("the %s good offers a grade disclosure" % good_needle, toggle != null)
	if toggle == null:
		return
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(),
		toggle.get_global_rect().get_center())
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	InputProbe.release_left(viewport, point)
	await h._settle()

## The disclosure on the good whose line names `good_needle`, or `null`.
func _grades_toggle(good_needle: String) -> Button:
	for line in _good_lines(_parties_zone(), []):
		if _line_names(line, good_needle):
			for child in (line as Node).get_children():
				if child is Button and (child as Button).has_meta(
						HudWidgets.CARGO_GRADES_TOGGLE_META):
					return child as Button
	return null

## Every good's main line under `root`, in list order.
func _good_lines(root: Node, out: Array) -> Array:
	if root is HBoxContainer and (root as HBoxContainer).has_meta(HudWidgets.CARGO_GOOD_ROW_META):
		out.append(root)
	for child in root.get_children():
		_good_lines(child, out)
	return out

## The names of every good on the cargo list, in list order.
func _good_names() -> Array[String]:
	var names: Array[String] = []
	for line in _good_lines(_parties_zone(), []):
		for child in (line as Node).get_children():
			if child is VBoxContainer and (child as VBoxContainer).get_child_count() > 0 \
					and (child as VBoxContainer).get_child(0) is Label:
				names.append(((child as VBoxContainer).get_child(0) as Label).text)
	return names

## A good's second line (`30.2 held · 2 grades`, plus `weighs 1.5 each` off the unit).
func _good_subline(good_needle: String) -> String:
	for line in _good_lines(_parties_zone(), []):
		if not _line_names(line, good_needle):
			continue
		for child in (line as Node).get_children():
			if child is VBoxContainer and (child as VBoxContainer).get_child_count() > 1:
				return ((child as VBoxContainer).get_child(1) as Label).text
	return ""

## **THE OPENING SHEET** — no destination, nothing loaded, every good collapsed. The Send states BOTH
## its reasons; the hide good states its held total, its grade count and its weight; a material the
## band holds none of draws no row; a good of one grade draws no disclosure; and no grade text is on
## the sheet until a good is opened.
func _assert_opening_sheet() -> void:
	var send := Q.find_meta_node(_parties_zone(), HudWidgets.SEND_TRADE_CONFIRM_META) as Button
	var both := HudComposeVocab.TRADE_SEND_REASON_SEPARATOR.join(PackedStringArray([
		HudComposeVocab.TRADE_SEND_NEEDS_DESTINATION, HudComposeVocab.TRADE_SEND_NEEDS_CARGO]))
	h._assert_hud("the empty sheet's Send is greyed with BOTH reasons (\"%s\")"
			% (send.tooltip_text if send != null else "<none>"),
		send != null and send.disabled and send.tooltip_text == both)
	h._assert_hud("…and writes both under it", _send_reason_text() == both)
	h._assert_hud("the To row asks for a band, in warning ink",
		Q.find_meta_node(_parties_zone(), BandPanelController.TRADE_DESTINATION_UNSET_META) != null
			and _sheet_text().contains(HudComposeVocab.TRADE_DESTINATION_NONE))
	h._assert_hud("one row per GOOD, in list order — food, hay, then each material held (%s)"
			% str(_good_names()),
		str(_good_names()) == str(["Food", "Hay", "Hide", "Bone", "Wood"]))
	h._assert_hud("…a material the band holds none of draws no row",
		not _good_names().has("Stone"))
	var hide_held := SHIPPER_FAIR_HIDE_HELD + SHIPPER_EXCELLENT_HIDE_HELD
	h._assert_hud("the hide good states its held total, its grades and its weight (%s)"
			% _good_subline(HIDE_GOOD),
		_good_subline(HIDE_GOOD) == HudComposeVocab.TRADE_CARGO_SUB_SEPARATOR.join(PackedStringArray([
			HudComposeVocab.TRADE_CARGO_HELD_FORMAT % (HudCraftingVocab.BATCH_AMOUNT_FORMAT % hide_held),
			HudComposeVocab.TRADE_CARGO_GRADES_FORMAT % 2])))
	h._assert_hud("…a weight of exactly 1 is not stated, hide being one unit of pack per unit (%s)"
			% _good_subline(HIDE_GOOD),
		not _good_subline(HIDE_GOOD).contains("weighs"))
	h._assert_hud("…and the bone, at its own 1.5, states it (%s)" % _good_subline("Bone"),
		_good_subline("Bone").contains(HudComposeVocab.TRADE_CARGO_WEIGHT_FORMAT
			% (HudCraftingVocab.BATCH_AMOUNT_FORMAT % BONE_CARRY_WEIGHT)))
	h._assert_hud("…the food states no weight, one unit being one unit of pack (%s)"
			% _good_subline(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL),
		_good_subline(HudComposeVocab.COMPOSE_CARGO_FOOD_LABEL) == HudComposeVocab.TRADE_CARGO_HELD_FORMAT
			% (HudCraftingVocab.BATCH_AMOUNT_FORMAT % SHIPPER_PROVISIONS))
	h._assert_hud("the grades are collapsed — no grade text on the sheet",
		not _sheet_text().contains(EXCELLENT_HIDE_GRADE))
	h._assert_hud("…a good of several grades offers the disclosure, one of a single grade does not",
		_grades_toggle(HIDE_GOOD) != null and _grades_toggle("Wood") == null
			and _grades_toggle(BONE_ROW) == null)
	await _open_grades(HIDE_GOOD)
	await h._save("trade_cargo_grades_open")
	h._assert_hud("opening the hide shows both grades, BEST FIRST, with the full axis text",
		_sheet_text().find(EXCELLENT_HIDE_GRADE) >= 0
			and _sheet_text().find(EXCELLENT_HIDE_GRADE) < _sheet_text().find(FAIR_HIDE_ROW))
	await _open_grades(HIDE_GOOD)
	h._assert_hud("…and pressing it again folds them", not _sheet_text().contains(EXCELLENT_HIDE_GRADE))

## **BEST GRADE FIRST.** The reference manifest loaded 4 onto the hide GOOD; with its grades open, the
## excellent pile carries all 4 and the fair none. Three more presses spill past the excellent pile's
## 6 into the fair one, and a `−` on the good gives back the WORST first. The good is put back at 4.
func _assert_best_grade_first() -> void:
	await _open_grades(HIDE_GOOD)
	h._assert_hud("the good's `+` loaded the BEST grade first (%s / %s)"
			% [_cargo_field_text(EXCELLENT_HIDE_GRADE), _cargo_field_text(FAIR_HIDE_ROW)],
		_cargo_field_text(EXCELLENT_HIDE_GRADE) == _typed(LOADED_HIDE)
			and _cargo_field_text(FAIR_HIDE_ROW) == _typed(0.0))
	_load(HIDE_GOOD, SPILL_PRESSES)
	await h._settle()
	h._assert_hud("…and spills into the next grade only once the best is exhausted (%s / %s)"
			% [_cargo_field_text(EXCELLENT_HIDE_GRADE), _cargo_field_text(FAIR_HIDE_ROW)],
		_cargo_field_text(EXCELLENT_HIDE_GRADE) == _typed(SHIPPER_EXCELLENT_HIDE_HELD)
			and _cargo_field_text(FAIR_HIDE_ROW)
				== _typed(LOADED_HIDE + SPILL_PRESSES - SHIPPER_EXCELLENT_HIDE_HELD))
	_unload(HIDE_GOOD, SPILL_PRESSES)
	await h._settle()
	h._assert_hud("…and a `−` on the good gives back the WORST grade first (%s / %s)"
			% [_cargo_field_text(EXCELLENT_HIDE_GRADE), _cargo_field_text(FAIR_HIDE_ROW)],
		_cargo_field_text(EXCELLENT_HIDE_GRADE) == _typed(LOADED_HIDE)
			and _cargo_field_text(FAIR_HIDE_ROW) == _typed(0.0))
	await _open_grades(HIDE_GOOD)

## How many presses take the hide past its best pile — enough to spill, short of the pack.
const SPILL_PRESSES := 3.0

## Press a good's `−` `amount / step` times.
func _unload(needle: String, amount: float) -> void:
	var presses := int(round(amount / HudComposeVocab.COMPOSE_CARGO_STEP))
	for i in presses:
		var minus := _cargo_control(_parties_zone(), needle, HudWidgets.CARGO_CONTROL_MINUS)
		if minus == null or (minus as Button).disabled:
			break
		(minus as Button).emit_signal("pressed")

## **THE COMMAND IS THE ONE THE SHEET ALWAYS SENT FOR THIS CARGO** — one line per PILE, in the band's
## own pile order, the food first: 12 food and 4 of the excellent hide, which is where the good's `+`
## put them. Asserted on the payload's cargo AND on the line `Main` formats from it.
func _assert_the_command_is_unchanged(payload: Dictionary) -> void:
	var want := [
		{"id": HudConst.STORE_ITEM_PROVISIONS, "is_material": false, "amount": LOADED_FOOD},
		{"id": "hide", "is_material": true, "amount": LOADED_HIDE},
	]
	var got: Array = payload.get("cargo", [])
	h._assert_hud("the shipment's cargo is one line per pile, best hide first (%s)" % str(got),
		str(got) == str(want))
	# …and the LINE is the one the per-pile manifest formats to: the same payload carrying the pile
	# list spelled out above, through `Main`'s own formatter.
	var line := String(MAIN_SCRIPT.format_send_trade_expedition(payload).get("line", ""))
	var today := payload.duplicate(true)
	today["cargo"] = want
	var want_line := String(MAIN_SCRIPT.format_send_trade_expedition(today).get("line", ""))
	h._assert_hud("…and the command line is today's (%s)" % line,
		line != "" and line == want_line and line.contains("material hide"))

## **THE PROTOTYPE'S OWN SCENE** — the band, goods and numbers of the approved trade-sheet prototype:
## 1 porter of 2 free at 6 a porter, Rushford picked 3 tiles NE, Food 77.7, Hay 6 at half weight,
## Bone / Fibre / Hide in grades, Wood in one, and no Stone. Rendered for the side-by-side; its one
## claim is the To row, which no other state composes from a bearing.
func _render_prototype_scene() -> void:
	h._hud.close_verb_form()
	var band := _prototype_band()
	var rushford := BandFx.band_fixture()
	rushford["name"] = PROTOTYPE_DEST_NAME
	rushford["id"] = PROTOTYPE_DEST_NAME
	rushford["entity"] = PROTOTYPE_DEST_ENTITY
	rushford = BandFx.with_band_id(rushford)
	rushford["pos"] = [PROTOTYPE_DEST_TILE.x, PROTOTYPE_DEST_TILE.y]
	rushford["labor_assignments"] = []
	h._hud.update_band_alerts([band, rushford])
	h._hud.update_connections([{
		"observer_band_id": int(band["band_id"]),
		"subject_band_id": int(rushford["band_id"]),
		"strength": TIE_STRENGTH_LIVE,
		"last_seen_x": PROTOTYPE_DEST_TILE.x, "last_seen_y": PROTOTYPE_DEST_TILE.y,
		"last_seen_turn": NEIGHBOUR_LAST_SEEN_TURN, "last_contact_turn": NEIGHBOUR_LAST_SEEN_TURN,
		"first_contact_turn": NEIGHBOUR_LAST_SEEN_TURN,
	}])
	h._hud.show_unit_selection(band)
	await h._settle()
	var verb := _verb_button(HudComposeVocab.VERB_TRADE)
	if verb != null:
		verb.emit_signal("pressed")
	await h._settle()
	h._hud.notify_targeting_click(_tile_info(PROTOTYPE_DEST_TILE))
	await h._settle()
	await h._save("trade_sheet_prototype")
	var to_row := Q.find_meta_node(_parties_zone(), HudWidgets.READ_ONLY_FIELD_META)
	h._assert_hud("the To row names the band and where it stands (%s)" % _collect_text(to_row).strip_edges(),
		to_row != null and _collect_text(to_row).contains(HudComposeVocab.TRADE_DESTINATION_FORMAT % [
			PROTOTYPE_DEST_NAME, PROTOTYPE_DEST_WHERE]))
	h._hud.close_verb_form()
	h._hud.update_connections(_connections())
	h._hud.update_band_alerts([_shipper_band(), _neighbour_band()])
	await h._settle()

## **THE PEOPLES TAB** (issue #549) — the shipper's ties on its own tab of the 380px RIGHT dock, the
## narrowest band column the panel ships. One tie per state the row can be in: GROWING (contact this
## turn), FADING (no contact, strength left), PARKED (strength 0), plus a subject absent from the
## roster named by its remembered `subject_name`, one named by where it was, and enough more that the
## list must scroll. Then a band that knows nobody, for the empty line.
##
## The roster ORDER is asserted by `subject_band_id` off each row's meta: live ties by strength,
## strongest first, then parked by last contact — and the two fading ties are given strengths that
## reverse their id order, so a roster sorted by id alone fails.
func _render_connections_roster(panel: BandCityPanel, home_band: Dictionary) -> void:
	var prior_turn: int = h._hud._band_labor.current_turn()
	h._hud.update_overlay(ROSTER_TURN, {})
	panel.set_active_tab(BandCityPanel.ZONE_PEOPLES)
	h._hud.update_connections(_roster_ties())
	h._hud.update_band_alerts([home_band, _neighbour_band()])
	h._hud.show_unit_selection(home_band)
	await h._settle()
	await h._save("connections_roster")
	var block := panel._zones.get(BandCityPanel.ZONE_PEOPLES) as Control
	h._assert_hud("the band page carries a Peoples roster", block != null)
	var rows := _roster_rows(block)
	var order: Array = rows.map(func(r: Control) -> int:
		return int(r.get_meta(HudConnectionsVocab.ROW_META)))
	var want_order: Array = [
		BandFx.FIXTURE_BAND_ID_OFFSET + NEIGHBOUR_ENTITY,
		BandFx.FIXTURE_BAND_ID_OFFSET + FOREIGN_NAMED_ENTITY,
		BandFx.FIXTURE_BAND_ID_OFFSET + FOREIGN_UNNAMED_ENTITY,
	]
	for i in ROSTER_EXTRA_TIES:
		want_order.append(BandFx.FIXTURE_BAND_ID_OFFSET + ROSTER_EXTRA_ENTITY_BASE + i)
	want_order.append(BandFx.FIXTURE_BAND_ID_OFFSET + PARKED_ENTITY)
	var tie_count := _roster_ties().size()
	h._assert_hud("the Peoples tab is its own zone, shown on the side dock",
		panel.shows_zone(BandCityPanel.ZONE_PEOPLES)
			and panel._zones.get(BandCityPanel.ZONE_PEOPLES) is Node)
	h._assert_hud("the band zone carries no roster any more",
		panel._zones.get(BandCityPanel.ZONE_BAND) is Node and (panel._zones.get(
			BandCityPanel.ZONE_BAND) as Node).find_child(HudConnectionsVocab.BLOCK_NAME, true, false)
			== null)
	h._assert_hud("every tie has its row, no cap (%d of %d)" % [_roster_rows(block).size(), tie_count],
		_roster_rows(block).size() == tie_count)
	h._assert_hud("the tab badge counts the ties (%s)" % _peoples_badge(panel),
		_peoples_badge(panel) == str(tie_count))
	var list: ScrollContainer = panel._narrow_scroll
	h._assert_hud("the rows are blocks of the page's ONE vertical scroll, which holds no scroll of its own",
		list != null and block != null and list.is_ancestor_of(block)
			and block.find_children("*", "ScrollContainer", true, false).is_empty())
	var rows_height := block.get_combined_minimum_size().y if block != null else 0.0
	h._assert_hud("...and the list is long enough that it must scroll (%.0f of %.0f)" % [
		rows_height, list.size.y if list != null else 0.0],
		list != null and block != null and rows_height > list.size.y)
	# The scrollbar has a gutter of its own: every row ends clear of the bar's left edge.
	var vbar: VScrollBar = list.get_v_scroll_bar() if list != null else null
	var bar_left: float = vbar.get_global_rect().position.x if vbar != null else 0.0
	var widest_right := 0.0
	for row_variant in rows:
		widest_right = maxf(widest_right, (row_variant as Control).get_global_rect().end.x)
	h._assert_hud("…and every row ends clear of the scrollbar (rows end %.0f, bar starts %.0f)" % [
		widest_right, bar_left], vbar != null and vbar.visible and not rows.is_empty()
		and widest_right <= bar_left + ROSTER_EDGE_TOLERANCE)
	h._assert_hud("one row per tie, live by strength then parked (%s, want %s)" % [order, want_order],
		order == want_order)
	h._assert_hud("every row is at most two lines", rows.all(func(r: Control) -> bool:
		return r.get_child_count() <= 2))
	var text := _collect_text(block)
	h._assert_hud("a roster band is named as the cycler names it (%s)" % NEIGHBOUR_DISPLAY_NAME,
		_row_text(rows, 0).contains(NEIGHBOUR_DISPLAY_NAME))
	h._assert_hud("a band absent from the roster is named by the name it answered to (%s)"
		% FOREIGN_NAME, _row_text(rows, 1).contains(FOREIGN_NAME))
	h._assert_hud("…and one with no remembered name is named by where it was",
		_row_text(rows, 2).contains(HudComposeVocab.COMPOSE_DESTINATION_REMEMBERED_LABEL_FORMAT % [
			FOREIGN_UNNAMED_SEEN.x, FOREIGN_UNNAMED_SEEN.y]))
	h._assert_hud("no raw band id reaches the roster", not text.contains(
		str(BandFx.FIXTURE_BAND_ID_OFFSET + FOREIGN_NAMED_ENTITY)))
	h._assert_hud("the tie seen this turn reads growing",
		_row_text(rows, 0).contains(String(HudConnectionsVocab.STATE_WORDS[HudConnectionsVocab.STATE_GROWING])))
	h._assert_hud("a tie with strength left and no contact reads fading",
		_row_text(rows, 1).contains(String(HudConnectionsVocab.STATE_WORDS[HudConnectionsVocab.STATE_FADING])))
	h._assert_hud("a band seen in the turn that just resolved reads `In sight at`, not `may have moved`",
		_row_text(rows, 0).contains(HudConnectionsVocab.IN_SIGHT_FORMAT % [
			NEIGHBOUR_LAST_SEEN.x, NEIGHBOUR_LAST_SEEN.y])
		and not _row_text(rows, 0).contains("may have moved"))
	h._assert_hud("an older sighting keeps the remembered sentence, worded as one",
		_row_text(rows, 1).contains("they may have moved since")
		and not _row_text(rows, 1).contains("In sight"))
	var parked_row: Control = rows[rows.size() - 1] if not rows.is_empty() else null
	var parked_word := _label_with_text(parked_row,
		String(HudConnectionsVocab.STATE_WORDS[HudConnectionsVocab.STATE_PARKED]))
	h._assert_hud("the parked tie is SHOWN, its state in amber", parked_word != null
		and parked_word.get_theme_color("font_color").is_equal_approx(HudStyle.WARN))
	var parked_hint := _label_with_text(parked_row,
		HudConnectionsVocab.PARKED_HINT_FORMAT % [PARKED_LAST_SEEN.x, PARKED_LAST_SEEN.y,
			PARKED_LAST_SEEN_TURN])
	h._assert_hud("…and its second line says what to do, amber beside it", parked_hint != null
		and parked_hint.get_theme_color("font_color").is_equal_approx(HudStyle.WARN))
	# The tab's own scroll is the column the rows are laid out in. Its horizontal scroll is disabled,
	# so a block whose MINIMUM width exceeded it would be clipped rather than scrolled.
	var scroll: Control = list
	var column_width: float = scroll.size.x if scroll != null else -1.0
	var min_width: float = block.get_combined_minimum_size().x if block != null else INF
	var zone_right := block.get_global_rect().end.x if block != null else 0.0
	h._assert_hud("the block's minimum width fits the narrow dock's Peoples column (%.0f of %.0f)" % [
		min_width, column_width], block != null and scroll != null
		and min_width <= column_width + ROSTER_EDGE_TOLERANCE)
	h._assert_hud("…and no row runs past the block", block != null
		and rows.all(func(r: Control) -> bool:
			return r.get_global_rect().end.x <= zone_right + ROSTER_EDGE_TOLERANCE))

	# **A TIES-ONLY FRAME** — the `connections` section moves and populations do not, so nothing
	# drives `update_band_alerts`. The roster must still read the new ties on this frame, re-filled in
	# place: the tab and its scroll are the SAME nodes before and after, which is what says no full
	# re-render was taken to get there. One more tie is met, so the badge must move too.
	# The list scrolled to its end, so the parked tie at the foot is on the frame too.
	if list != null:
		list.scroll_vertical = int(rows_height)
	await h._settle()
	await h._save("connections_roster_scrolled")
	h._assert_hud("…and scrolled to its end the parked tie is in view",
		list != null and parked_row != null and list.get_global_rect().encloses(
			parked_row.get_global_rect().grow(-ROSTER_EDGE_TOLERANCE)))
	if list != null:
		list.scroll_vertical = 0
	var moved := _roster_ties()
	moved.append(_tie(ROSTER_NEW_ENTITY, TIE_STRENGTH_LIVE, NEIGHBOUR_LAST_SEEN, ROSTER_RESOLVED_TURN))
	for tie_variant in moved:
		var tie: Dictionary = tie_variant
		if int(tie["subject_band_id"]) == BandFx.FIXTURE_BAND_ID_OFFSET + NEIGHBOUR_ENTITY:
			tie["strength"] = TIES_ONLY_NEIGHBOUR_STRENGTH
			tie["last_contact_turn"] = ROSTER_TURN - FADING_TURNS_AGO
			tie["last_seen_turn"] = ROSTER_TURN - FADING_TURNS_AGO   # a sighting is stamped with its contact
	h._hud.update_connections(moved)
	await h._settle()
	await h._save("connections_roster_ties_only")
	var refreshed_block := panel._zones.get(BandCityPanel.ZONE_PEOPLES) as Control
	var refreshed_rows := _roster_rows(refreshed_block)
	var neighbour_row := ""
	for row_variant in refreshed_rows:
		var row: Control = row_variant
		if int(row.get_meta(HudConnectionsVocab.ROW_META)) \
				== BandFx.FIXTURE_BAND_ID_OFFSET + NEIGHBOUR_ENTITY:
			neighbour_row = _collect_text(row)
	h._assert_hud("a ties-only frame updates the roster: the neighbour reads %s and fading (%s)" % [
		HudConnectionsVocab.STRENGTH_FORMAT % HudFormat.progress_percent(TIES_ONLY_NEIGHBOUR_STRENGTH),
		neighbour_row.replace("\n", " ")],
		neighbour_row.contains(HudConnectionsVocab.STRENGTH_FORMAT
			% HudFormat.progress_percent(TIES_ONLY_NEIGHBOUR_STRENGTH))
		and neighbour_row.contains(String(HudConnectionsVocab.STATE_WORDS[
			HudConnectionsVocab.STATE_FADING])))
	h._assert_hud("...by redrawing the page, whose ONE scroll is the same node",
		refreshed_block != null and panel._narrow_scroll == list)
	h._assert_hud("…and the tab badge follows the new tie count (%s, want %d)" % [
		_peoples_badge(panel), moved.size()], _peoples_badge(panel) == str(moved.size())
		and refreshed_rows.size() == moved.size())
	h._hud.update_connections(_roster_ties())
	await h._settle()

	# **THE EMPTY STATE** — the neighbour knows nobody: one line, no rows.
	h._hud.update_connections([])
	h._hud.show_unit_selection(_neighbour_band())
	await h._settle()
	await h._save("connections_roster_empty")
	var empty_block := panel._zones.get(BandCityPanel.ZONE_PEOPLES) as Control
	h._assert_hud("a band that has met nobody says so in one line",
		empty_block != null and _roster_rows(empty_block).is_empty()
			and _collect_text(empty_block).contains(HudConnectionsVocab.EMPTY))
	h._assert_hud("…and its Peoples tab carries no badge", _peoples_badge(panel) == "")

	h._hud.update_overlay(prior_turn, {})
	h._hud.update_connections(_connections())
	h._hud.update_band_alerts([home_band, _neighbour_band()])
	h._hud.show_unit_selection(home_band)
	await h._settle()

## The turn the roster states are rendered on; the growing tie's last contact is this turn.
const ROSTER_TURN := 40
## Contact stamps run one behind the frame's turn (`HudConnectionsVocab.RESOLVED_TURN_LAG`): a tie seen in
## the turn that just resolved carries THIS stamp, and is the one that reads growing / "In sight at".
const ROSTER_RESOLVED_TURN := ROSTER_TURN - HudConnectionsVocab.RESOLVED_TURN_LAG
## A subject the player's roster does not hold, remembered by name — and one remembered by nothing
## but its tile.
const FOREIGN_NAMED_ENTITY := 986
const FOREIGN_UNNAMED_ENTITY := 987
const FOREIGN_NAME := "Saltmarsh"
const FOREIGN_NAMED_SEEN := Vector2i(55, 30)
const FOREIGN_UNNAMED_SEEN := Vector2i(48, 14)
## Strengths for the two fading ties, deliberately in the REVERSE of their id order.
const FOREIGN_NAMED_STRENGTH := 0.4
const FOREIGN_UNNAMED_STRENGTH := 0.2
## How many turns ago the fading ties last saw contact.
const FADING_TURNS_AGO := 3
## The neighbour's strength in the ties-only frame, distinct from every other tie's so the claim
## reads its own row.
const TIES_ONLY_NEIGHBOUR_STRENGTH := 0.5
## Sub-pixel slack between a row's rect and its column's, for layout rounding.
const ROSTER_EDGE_TOLERANCE := 0.5
## Extra fading ties past the four named states, so the tab holds 30 — more than the 987px right-dock
## tab shows — and its list must scroll. Their
## strengths step down from just under the unnamed tie's, so they sort between it and the parked one.
const ROSTER_EXTRA_TIES := 26
const ROSTER_EXTRA_ENTITY_BASE := 1000
const ROSTER_EXTRA_STRENGTH_TOP := 0.19
const ROSTER_EXTRA_STRENGTH_STEP := 0.005
const ROSTER_EXTRA_NAME := "Hillfolk"
## The band first met in the ties-only frame.
const ROSTER_NEW_ENTITY := 1100

func _roster_ties() -> Array:
	var growing := _tie(NEIGHBOUR_ENTITY, TIE_STRENGTH_LIVE, NEIGHBOUR_LAST_SEEN, ROSTER_RESOLVED_TURN)
	growing["subject_name"] = NEIGHBOUR_DISPLAY_NAME
	var named := _tie(FOREIGN_NAMED_ENTITY, FOREIGN_NAMED_STRENGTH, FOREIGN_NAMED_SEEN,
		ROSTER_TURN - FADING_TURNS_AGO)
	named["subject_name"] = FOREIGN_NAME
	var unnamed := _tie(FOREIGN_UNNAMED_ENTITY, FOREIGN_UNNAMED_STRENGTH, FOREIGN_UNNAMED_SEEN,
		ROSTER_TURN - FADING_TURNS_AGO)
	unnamed["subject_name"] = ""
	var parked := _tie(PARKED_ENTITY, TIE_STRENGTH_PARKED, PARKED_LAST_SEEN, PARKED_LAST_SEEN_TURN)
	parked["subject_name"] = "Thornwick"
	# Listed out of order, so the roster's own sort is what the order claim tests.
	var ties: Array = [parked, unnamed, growing, named]
	for i in ROSTER_EXTRA_TIES:
		var extra := _tie(ROSTER_EXTRA_ENTITY_BASE + i,
			ROSTER_EXTRA_STRENGTH_TOP - ROSTER_EXTRA_STRENGTH_STEP * float(i), FOREIGN_NAMED_SEEN,
			ROSTER_TURN - FADING_TURNS_AGO)
		extra["subject_name"] = "%s %d" % [ROSTER_EXTRA_NAME, i + 1]
		ties.append(extra)
	return ties

## The Peoples tab's badge text, as the panel holds it.
func _peoples_badge(panel: BandCityPanel) -> String:
	return String((panel._tab_badges.get(BandCityPanel.ZONE_PEOPLES, {}) as Dictionary).get("text", ""))

func _roster_rows(block: Node, rows: Array = []) -> Array:
	if block == null:
		return rows
	for child in block.get_children():
		if child is Control and (child as Control).has_meta(HudConnectionsVocab.ROW_META):
			rows.append(child)
		else:
			_roster_rows(child, rows)
	return rows

func _row_text(rows: Array, index: int) -> String:
	return _collect_text(rows[index]) if index < rows.size() else ""

func _label_with_text(root: Node, text: String) -> Label:
	if root == null:
		return null
	if root is Label and (root as Label).text == text:
		return root as Label
	for child in root.get_children():
		var found := _label_with_text(child, text)
		if found != null:
			return found
	return null

const PROTOTYPE_BAND_ENTITY := 984
const PROTOTYPE_DEST_ENTITY := 985
const PROTOTYPE_BAND_NAME := "Firbrook"
const PROTOTYPE_DEST_NAME := "Rushford"
const PROTOTYPE_BAND_TILE := Vector2i(40, 20)
const PROTOTYPE_DEST_TILE := Vector2i(42, 18)
## What the To row must say of that tile from that band — the prototype's `3 tiles NE`.
const PROTOTYPE_DEST_WHERE := "3 tiles NE"
## A fixture value — the pre-#1074 pack one porter carried (7.0), NOT the shipped porter lift
## (`carry.carriers[porter].lift_per_worker`, 12.0). Nothing here checks it against the shipped row.
const PROTOTYPE_PER_PORTER := 7.0
const PROTOTYPE_IDLE := 2

func _prototype_band() -> Dictionary:
	var band := BandFx.band_fixture()
	band["name"] = PROTOTYPE_BAND_NAME
	band["id"] = PROTOTYPE_BAND_NAME
	band["entity"] = PROTOTYPE_BAND_ENTITY
	band = BandFx.with_band_id(band)
	band["pos"] = [PROTOTYPE_BAND_TILE.x, PROTOTYPE_BAND_TILE.y]
	band["stores"] = {"provisions": 77.7}
	band["fodder_store"] = 6.0
	band["idle_workers"] = PROTOTYPE_IDLE
	# The free-worker count is DERIVED from the head count less every staffed hand, so the fixture
	# states a working age equal to the idle it means.
	band["working_age"] = PROTOTYPE_IDLE
	band["labor_assignments"] = []
	band["carry_per_worker"] = PROTOTYPE_PER_PORTER
	_publish_catalogue()
	band["carry_fodder_weight"] = TRADE_FODDER_CARRY_WEIGHT
	band["material_batches"] = [
		_batch("bone", 2.9, [["dense", 0.9, "excellent"]]),
		_batch("bone", 3.8, [["dense", 0.7, "good"]]),
		_batch("bone", 1.2, [["dense", 0.5, "fair"]]),
		_batch("bone", 0.6, [["dense", 0.3, "poor"]]),
		_batch("fibre", 2.9, [["fineness", 0.9, "excellent"], ["strength", 0.7, "good"]]),
		_batch("fibre", 0.6, [["fineness", 0.7, "good"], ["strength", 0.7, "good"]]),
		_batch("fibre", 5.7, [["fineness", 0.5, "fair"], ["strength", 0.5, "fair"]]),
		_batch("fibre", 1.1, [["fineness", 0.5, "fair"], ["strength", 0.3, "poor"]]),
		_batch("hide", 1.2, [["toughness", 0.7, "good"], ["suppleness", 0.5, "fair"]]),
		_batch("hide", 9.0, [["toughness", 0.5, "fair"], ["suppleness", 0.7, "good"]]),
		_batch("hide", 5.7, [["toughness", 0.5, "fair"], ["suppleness", 0.5, "fair"]]),
		_batch("wood", 4.0, [["straightness", 0.5, "fair"]]),
		_batch("stone", 0.0, [["hardness", 0.5, "fair"]]),
	]
	return band

## The band that sends the shipment. Its stores are what the manifest is drawn from, and its two
## shipment levers are what the mass meter is drawn against.
func _shipper_band() -> Dictionary:
	var band := BandFx.band_fixture()
	band["name"] = SHIPPER_DISPLAY_NAME
	band["id"] = SHIPPER_DISPLAY_NAME
	band["entity"] = SHIPPER_ENTITY
	band = BandFx.with_band_id(band)
	band["pos"] = [SHIPPER_TILE.x, SHIPPER_TILE.y]
	band["stores"] = {"provisions": SHIPPER_PROVISIONS}
	# **THE HAY LARDER IS NOT A `stores` KEY** — the wire publishes it as the cohort's own
	# `fodder_store`, a second larder that never converts into the first.
	band["fodder_store"] = SHIPPER_FODDER
	band["idle_workers"] = 9
	band["labor_assignments"] = []
	band["band_move_tiles_per_turn"] = BAND_MOVE_TILES_PER_TURN
	band["carry_per_worker"] = TRADE_PER_WORKER_CARRY
	_publish_catalogue()
	band["carry_fodder_weight"] = TRADE_FODDER_CARRY_WEIGHT
	band["material_batches"] = _shipper_batches()
	return band

## The band the shipment is FOR. It is in the roster, so the picker names it exactly as the cycler
## does — which is the case a tie's subject takes whenever the player still holds the band.
func _neighbour_band() -> Dictionary:
	var band := BandFx.band_fixture()
	band["name"] = NEIGHBOUR_DISPLAY_NAME
	band["id"] = NEIGHBOUR_DISPLAY_NAME
	band["entity"] = NEIGHBOUR_ENTITY
	band = BandFx.with_band_id(band)
	band["pos"] = [NEIGHBOUR_LAST_SEEN.x, NEIGHBOUR_LAST_SEEN.y]
	band["labor_assignments"] = []
	return band

## **FOUR PILES, TWO OF THEM ONE MATERIAL AT TWO RATINGS.** That pair is the whole reason a manifest
## row shows its rating: a mammoth hide and a hare pelt are both `hide`, and a picker that merged them
## would offer a quantity of something the band does not hold.
func _shipper_batches() -> Array:
	return [
		_batch("hide", SHIPPER_FAIR_HIDE_HELD,
			[["tough", 0.45, "fair"], ["supple", 0.58, "good"]]),
		_batch("hide", SHIPPER_EXCELLENT_HIDE_HELD,
			[["tough", 0.90, "excellent"], ["supple", 0.15, "poor"]]),
		_batch("bone", SHIPPER_BONE_HELD, [["dense", 0.82, "excellent"], ["long", 0.35, "fair"]]),
		# One grade of wood — a good with no disclosure — and a STONE pile the band holds none of,
		# which must draw no row at all.
		_batch("wood", SHIPPER_WOOD_HELD, [["straight", 0.50, "fair"]]),
		_batch("stone", 0.0, [["hard", 0.50, "fair"]]),
	]

## The BONE pile, named because the typed-clamp state above is measured against it: it is small
## enough that the PILE is what clamps a large typed amount there, while the pack still has room.
const SHIPPER_BONE_HELD := 3.1

## …and the FAIR-hide pile, which is the case the other way round: large enough that the PACK is what
## clamps a large typed amount into it, on a ceiling that is not a whole tenth.
const SHIPPER_FAIR_HIDE_HELD := 24.2

## …the EXCELLENT-hide pile, the best grade the reference manifest's hide is loaded from.
const SHIPPER_EXCELLENT_HIDE_HELD := 6.0

## …and one grade of wood, the good that offers no disclosure.
const SHIPPER_WOOD_HELD := 4.0

func _batch(material_id: String, amount: float, readings: Array) -> Dictionary:
	var rows: Array = []
	for reading in readings:
		rows.append({"axis": String(reading[0]), "value": float(reading[1]),
			"band_name": String(reading[2])})
	return {"material_id": material_id, "amount": amount, "readings": rows, "variety_name": ""}

## The shipper's TIES — one live, one parked, both DIRECTED from this band. Every row is the wire's
## own shape: two ids, a strength, a remembered position and three turn stamps, with no faction
## column anywhere, because faction is a property of the endpoint.
func _connections() -> Array:
	return [
		_tie(NEIGHBOUR_ENTITY, TIE_STRENGTH_LIVE, NEIGHBOUR_LAST_SEEN, NEIGHBOUR_LAST_SEEN_TURN),
		_tie(PARKED_ENTITY, TIE_STRENGTH_PARKED, PARKED_LAST_SEEN, PARKED_LAST_SEEN_TURN),
	]

func _tie(subject_entity: int, strength: float, last_seen: Vector2i, turn: int) -> Dictionary:
	return {
		"observer_band_id": BandFx.FIXTURE_BAND_ID_OFFSET + SHIPPER_ENTITY,
		"subject_band_id": BandFx.FIXTURE_BAND_ID_OFFSET + subject_entity,
		"strength": strength,
		"last_seen_x": last_seen.x,
		"last_seen_y": last_seen.y,
		"last_seen_turn": turn,
		"last_contact_turn": turn,
		"first_contact_turn": turn,
	}

## The party walking the shipment. **Its destination NAME is what renders and its destination BAND is
## the key the command addresses** — both are on the fixture, so the assertion that the id never
## reaches the screen has something to find if it does.
func _trade_party() -> Dictionary:
	return {
		"id": "Traders 1",
		"size": TRADE_PARTY_WORKERS,
		"entity": TRADE_PARTY_ENTITY,
		"faction": 0,
		"pos": [67, 20],
		"turns_of_food": 6.0,
		"stores": {"provisions": 5.0},
		"is_expedition": true,
		"expedition_mission": "trade",
		"expedition_phase": "outbound",
		"expedition_destination_band": BandFx.FIXTURE_BAND_ID_OFFSET + NEIGHBOUR_ENTITY,
		# **EMPTY, WHICH IS WHAT EVERY LIVE SHIPMENT PUBLISHES.** Bands have no names in this game, so
		# the sim declines to guess rather than shipping the unit archetype it briefly did. The row is
		# therefore a test of the CLIENT's fallback — its own label for that band, joined on the id
		# beside it — and a fixture carrying a name would have tested nothing that ships.
		"expedition_destination_name": "",
		"expedition_cargo_food": PARTY_CARGO_FOOD,
		"expedition_cargo_fodder": PARTY_CARGO_FODDER,
		"expedition_cargo_materials": [
			{"material_id": "hide", "amount": PARTY_CARGO_HIDE},
			{"material_id": "bone", "amount": PARTY_CARGO_BONE},
		],
		"expedition_carry_cap": PARTY_CARGO_CAP,
		# **THE HAY LEVER RIDES EVERY COHORT**, party included, and the `Carrying:` row needs it plus the
		# catalogue's material weights: what the cap is checked against is
		# `food + fodder_weight × hay + Σ (material × its carry_weight)`.
		"carry_fodder_weight": TRADE_FODDER_CARRY_WEIGHT,
		"tile_info": {
			"x": 67, "y": 20,
			"terrain_label": "Prairie Steppe",
			"tags_text": "Fertile",
			"visibility_state": "active",
			"food_module": "",
			"food_module_label": "None",
		},
	}
