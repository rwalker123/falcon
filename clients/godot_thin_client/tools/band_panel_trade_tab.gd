extends RefCounted

## **THE BAND DOCK'S TRADE TAB** (issue #731) — `band_panel_preview`'s states for it, in a file of their
## own so the tab's fixtures and claims do not grow the 25k-line harness. Driven from the harness's run
## order (`h`), rendering into the same long-lived panel, and APPENDED LAST so no earlier frame moves.
##
## The frames: the narrow tab on a busy turn, a good's hover card, the camps list (unscoped and scoped
## to food) hanging under its row, a folded direction and its `N more shipments` list, the empty turn,
## the wide shell's option (iii) layout (Trade under Parties, the shell threshold still 1190) and a
## list opening off a bottom dock's row. **The tab is ONE scroll of three sections now** (waiting on an
## answer, this turn, history -- the Dealings tab merged in) and the SHORT tier is gone: the full tier
## is always drawn. The claims are what a frame cannot say: which causes reached the tab, the badge
## rule, the relay's first hop, the friction row, and that the tab owns exactly one scroll.

const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")

## The harness node — `_hud`, `_panel`, `_settle`, `_save`, `_assert_band_panel`, …
var h

## The network's five camps. `ASHFELL` is the panel's subject and keeps the harness band's entity so
## the panel resolves to it; the others are this file's own.
const ASHFELL := 904
const BARROWMERE := 911
const BITTERBROOK := 912
const ALDERFEN := 913
const EMBERLY := 914
const NETWORK_ID := 7
## The network's longest link — `supply_network_span_tiles`, the same at every member.
const NETWORK_SPAN := 5
## A band the shipments name that is NOT in the network — a foreign people's camp.
const DUSKWATER_ID := 6120
const DUSKWATER_NAME := "Duskwater"
const FOREIGN_FACTION := 1

## Positions (odd-r offset) — Emberly is the relay, reachable only through Barrowmere.
const POS := {
	ASHFELL: Vector2i(71, 18), BARROWMERE: Vector2i(73, 18), BITTERBROOK: Vector2i(75, 18),
	ALDERFEN: Vector2i(66, 18), EMBERLY: Vector2i(76, 18),
}
const NAMES := {
	ASHFELL: "Ashfell", BARROWMERE: "Barrowmere", BITTERBROOK: "Bitterbrook",
	ALDERFEN: "Alderfen", EMBERLY: "Emberly",
}

## The rung ids the links stand on, and the published ladder they join (`route_rungs`).
const RUNG_PATH := "route:path"
const RUNG_TRAIL := "route:trail"
const RUNG_DIRT := "route:dirt_road"
const RUNG_PAVED := "route:paved_road"

## **THE BUSY TURN'S FIGURES.** Food pooled in 6.4 at Ashfell; Barrowmere and Bitterbrook gave 3.4 and
## 3.3, so the network's nets sum to -0.3 — the friction row. Bone moves at three ratings; the tab
## states its NET (0.8 - 0.4 + 0.3 = 0.7) and the hover card the three piles.
const FOOD_POOLED_IN := 6.4
const FOOD_BARROW_OUT := 3.4
const FOOD_BITTER_OUT := 3.3
const FODDER_POOLED_OUT := 2.0
const BONE_GOOD_IN := 0.8
const BONE_FAIR_OUT := 0.4
const BONE_EXCELLENT_IN := 0.3
const HIDE_POOLED_IN := 0.02
const HIDE_SHIPPED_IN := 1.5
const BONE_SHIPPED_IN := 0.6
const FOOD_SHIPPED_OUT := 12.0
const WOOD_SHIPPED_OUT := 1.1
## Two causes on the same turn the tab must NOT show.
const FOOD_PARTY_HOME := 3.1
const FOOD_DOWRY_OUT := 18.0
const BARROWMERE_BONE_OUT := 0.8
## Food the outlook state's band pools away each turn — past its surplus, so its larder empties.
const OUTLOOK_POOLED_OUT := 4.0
## The cancelled and the late-returned shipments' parties and cargo.
const CANCEL_PARTY := 7301
const RETURN_PARTY := 7302
const CANCEL_FOOD := 12.0
const RETURN_HIDE := 1.5
const IMPORT_PARTY := 7001
const EXPORT_PARTY := 7002
## The busiest turn: every good the busy turn moves plus four more, and fifteen shipments.
const BUSIEST_EXTRA_GOODS := ["fibre", "wood", "stone", "hurdles"]
const BUSIEST_EXTRA_AMOUNT := 0.9
const BUSIEST_IMPORTS := 7
const BUSIEST_EXPORTS := 8
const BUSIEST_BASE_PARTY := 7200
const BUSIEST_AMOUNT_STEP := 1.3
## The fold state: this many imports, which is past `SHIPMENT_FOLD_TRIGGER`.
const MANY_IMPORTS := 6
const MANY_IMPORT_BASE_PARTY := 7100
const MANY_IMPORT_AMOUNT_STEP := 1.5

## Canvases: a tall side dock (the narrow tab), the 1920 bottom dock (the wide shell), and a narrow
## bottom dock (the tabbed shell at a strip's height, where the tab simply scrolls).
const SIDE_CANVAS := Vector2i(1500, 900)
const WIDE_CANVAS := Vector2i(1920, 1080)
## A second wide canvas to resize through and back — still wide, so the shell does not flip.
const WIDE_RESIZE_CANVAS := Vector2i(2000, 1080)
const NARROW_BOTTOM_CANVAS := Vector2i(1100, 800)
## The three-zone threshold (issue #731 option iii leaves it here), asserted against the panel's own.
const THREE_ZONE_SHELL_MIN_WIDTH := 1190.0
## The wide-shell Peoples section's fixture: this many ties on Ashfell, to bands no roster holds.
const PEOPLES_WIDE_TIES := 3
const PEOPLES_WIDE_ENTITY_BASE := 950
const PEOPLES_WIDE_NAME := "Reedfolk"
const PEOPLES_WIDE_STRENGTH := 0.5
## How far a popover's edge may sit from where its row puts it — rounding to whole pixels, not slack.
const ADJACENCY_TOLERANCE := 1.5

func run(harness) -> void:
	h = harness
	h._hud.update_route_rungs(_rung_catalog())
	var panel: BandCityPanel = h._panel
	var trade: TradeZoneController = h._hud._bandpanel.trade_zone()
	var start_canvas: Vector2i = h._pinned_canvas

	# ---- 1. THE NARROW TAB, A BUSY TURN ---------------------------------------------------------
	await h._pin_canvas(SIDE_CANVAS)
	h._push_bands(_network(_busy_crossings()))
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_TRADE)
	await h._settle()
	await h._save("trade_tab_narrow_busy")
	h._assert_shell_is_wide(false, "trade_tab_narrow_busy")
	var zone: Control = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	h._assert_band_panel("the band page declares a Trade tab, and the narrow shell draws it",
		zone != null and panel.shows_zone(BandCityPanel.ZONE_TRADE))
	h._assert_band_panel("…in the FULL tier, the only tier there is",
		_find_named(zone, TradeZoneController.FULL_TIER_NAME) != null
			and _find_named(zone, "TradeShortTier") == null)
	var badge: Dictionary = panel._tab_badges.get(BandCityPanel.ZONE_TRADE, {})
	h._assert_band_panel("the tab's badge is the DEALINGS rule, so with nothing waiting it carries none even on a busy turn (got `%s`)"
		% String(badge.get("text", "")), String(badge.get("text", "")) == "" and not bool(badge.get("hot", false)))
	h._assert_band_panel("the tab holds its three sections in order: waiting on an answer, this turn, history",
		_sections_in_order(zone))
	var goods := _metas(zone, TradeZoneController.ROW_GOOD_META)
	h._assert_band_panel("the Local arm is one line per MOVING good, food and fodder first (got %s)" % str(goods),
		goods == ["provisions", "fodder", "bone"])
	var food_net := TradeLedger.goods_net(_subject())[0]
	h._assert_band_panel("…and food's line is the POOLED net alone — no homecoming, no dowry (%.1f)"
		% float(food_net[TradeLedger.GOOD_NET]),
		is_equal_approx(float(food_net[TradeLedger.GOOD_NET]), FOOD_POOLED_IN))
	# **A GOOD THAT NETS EVEN HAS NO ROW AND IS NOT COUNTED.** Hide pooled in at 0.02 this turn —
	# under the readout's one decimal — so the tab says nothing about it.
	h._assert_band_panel("…and hide, which netted even, has no row and is not counted (`%s`)"
			% HudTradeVocab.count_text(3, HudTradeVocab.GOOD_WORDS),
		_row(zone, TradeZoneController.ROW_GOOD_META, "hide") == null
			and _text_of(zone).contains(HudTradeVocab.count_text(3, HudTradeVocab.GOOD_WORDS))
			and not _text_of(zone).contains(HudTradeVocab.EVEN_WORD))
	var shipments := _metas(zone, TradeZoneController.ROW_SHIPMENT_META)
	h._assert_band_panel("the Route arm is one line per shipment — an import and an export (got %s)"
		% str(shipments), shipments == [DUSKWATER_NAME, NAMES[BITTERBROOK]])
	var marks := _find_all(zone, "FactionMark")
	var foreign := marks.filter(func(m): return (m as FactionMark).faction() == FOREIGN_FACTION)
	h._assert_band_panel("every counterparty carries a faction mark, and the foreign one is theirs (%d marks)"
		% marks.size(), marks.size() == 2 and foreign.size() == 1
			and (foreign[0] as Control).tooltip_text.contains(HudTradeVocab.FACTION_THEIRS))
	h._assert_scroll_only_where_sanctioned()
	h._assert_zone_content_fits()

	# ---- 2. A GOOD'S HOVER CARD ------------------------------------------------------------------
	var bone_row := _row(zone, TradeZoneController.ROW_GOOD_META, "bone")
	trade.show_hover_for(bone_row)
	await h._settle()
	await h._save("trade_tab_hover_bone")
	var card := trade.hover_card()
	h._assert_band_panel("bone's hover card lists its three rating piles, each with its own amount",
		card != null and card.visible and card.get_child(0).get_child_count() == 1 + 3)
	h._assert_band_panel("…beside the row, never over it",
		card != null and not card.get_global_rect().intersects(bone_row.get_global_rect()))
	card.dismiss()

	# ---- 3. THE CAMPS LIST, UNDER THE NETWORK LINE -------------------------------------------------
	trade.open_list(TradeZoneController.KIND_CAMPS)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_camps")
	var list := trade.list_body()
	var list_text := _text_of(list)
	h._assert_band_panel("the camps list lists every member, this band first (5 rows)",
		trade.is_list_open() and list.get_child_count() == 5)
	h._assert_band_panel("…a relay camp names the first hop on its chain (`via Barrowmere`)",
		list_text.contains(HudTradeVocab.VIA_FORMAT % NAMES[BARROWMERE]))
	h._assert_band_panel("…an unroaded link reads `open ground`, a roaded one the rung's own word",
		list_text.contains(HudTradeVocab.OPEN_GROUND_WORD) and list_text.contains("trail"))
	_assert_hangs_from_its_row("trade_tab_camps", trade, false)
	h._assert_scroll_only_where_sanctioned()
	# The row that opened it closes it.
	trade.open_list(TradeZoneController.KIND_CAMPS)
	await h._settle()
	h._assert_band_panel("…and the row that opened the list closes it again",
		not trade.is_list_open())

	trade.open_list(TradeZoneController.KIND_CAMPS + TradeZoneController.KIND_SCOPE_SEPARATOR
		+ HudTradeVocab.COMMODITY_FOOD)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_camps_food")
	list_text = _text_of(list)
	h._assert_band_panel("scoped to food: `2 camps moved it; 2 sat even`",
		trade._popover_sub.text == HudTradeVocab.GOOD_SCOPE_SUMMARY_FORMAT % [
			HudTradeVocab.count_text(2, HudTradeVocab.CAMP_WORDS), 2])
	h._assert_band_panel("…and the friction row states what the distance ate (0.3)",
		list_text.contains(HudTradeVocab.LOST_IN_TRANSIT) and list_text.contains("%.1f"
			% (FOOD_BARROW_OUT + FOOD_BITTER_OUT - FOOD_POOLED_IN)))
	var food_anchor := trade.anchor_rect()
	_assert_hangs_from_its_row("trade_tab_camps_food", trade, false)
	# A DIFFERENT row swaps the content in place and re-anchors under itself.
	trade.open_list(TradeZoneController.KIND_CAMPS + TradeZoneController.KIND_SCOPE_SEPARATOR + "bone")
	await h._settle()
	await h._settle()
	h._assert_band_panel("another good's row swaps the list in place and re-anchors under itself",
		trade.is_list_open() and trade._popover_title.text == HudTradeVocab.GOOD_SCOPE_TITLE_FORMAT
			% TradeLedger.commodity_label("bone") and trade.anchor_rect().position.y
			> food_anchor.position.y)
	_assert_hangs_from_its_row("trade_tab_camps_bone", trade, false)
	# **A COUNT OF ONE READS SINGULAR.** Only Barrowmere moved bone besides this band.
	h._assert_band_panel("a count of one reads singular — `%s` (got `%s`)" % [
			HudTradeVocab.GOOD_SCOPE_SUMMARY_FORMAT % ["1 camp", 3], trade._popover_sub.text],
		trade._popover_sub.text == HudTradeVocab.GOOD_SCOPE_SUMMARY_FORMAT % ["1 camp", 3])
	trade.dismiss()

	# ---- 4. A FOLDED DIRECTION, AND ITS LIST -----------------------------------------------------
	h._push_bands(_network(_many_crossings()))
	await h._settle()
	await h._save("trade_tab_folded")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	var more := _find_meta(zone, TradeZoneController.ROW_OPENS_META, TradeZoneController.KIND_ROUTE_IN)
	h._assert_band_panel("six imports fold to the three largest plus `3 more shipments`",
		_metas(zone, TradeZoneController.ROW_SHIPMENT_META).size() == HudTradeVocab.SHIPMENT_FOLD_KEEP
			and more != null and _text_of(more).contains(HudTradeVocab.count_text(3, HudTradeVocab.MORE_SHIPMENT_WORDS)))
	trade.open_list(TradeZoneController.KIND_ROUTE_IN)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_more_shipments")
	h._assert_band_panel("…and the fold row opens every import in the list popover (6)",
		_metas(list, TradeZoneController.ROW_SHIPMENT_META).size() == MANY_IMPORTS)
	_assert_hangs_from_its_row("trade_tab_more_shipments", trade, false)
	trade.dismiss()

	# ---- 5. THE EMPTY TURN -----------------------------------------------------------------------
	h._push_bands(_network([]))
	await h._settle()
	await h._save("trade_tab_empty")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	badge = panel._tab_badges.get(BandCityPanel.ZONE_TRADE, {})
	h._assert_band_panel("the empty turn states the network, then says nothing crossed",
		_find_named(zone, TradeZoneController.NETWORK_LINE_NAME) != null
			and _text_of(zone).contains(HudTradeVocab.EMPTY_HEAD))
	h._assert_band_panel("…and carries no badge", String(badge.get("text", "")) == "")
	h._assert_band_panel("…while the other two sections keep their heads and say so (`Nothing waiting`, `No trades yet`)",
		_text_of(zone).contains(HudDealingsVocab.EMPTY) and _text_of(zone).contains(HudDealingsVocab.HISTORY_EMPTY))

	# ---- 5b. ONLY WHAT IS MOVING: three turns, one arm or none ----------------------------------
	# Only piles that net EVEN moved: nothing is on the tab, so it reads as the empty turn.
	h._push_bands(_network(_even_only_crossings()))
	await h._settle()
	await h._save("trade_tab_even_only")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	h._assert_band_panel("a turn whose pooled goods all net even reads as nothing crossed — no Local heading, no row",
		_text_of(zone).contains(HudTradeVocab.EMPTY_HEAD) and not _has_heading(zone, DetailFormat.TRANSFER_LABEL_LOCAL)
			and _metas(zone, TradeZoneController.ROW_GOOD_META).is_empty())
	# Pooling, and no shipment: the Trade route section is not drawn at all.
	h._push_bands(_network(_pooled_only(_busy_crossings())))
	await h._settle()
	await h._save("trade_tab_pooling_only")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	h._assert_band_panel("pooling and no shipment: Local exchange is drawn and Trade route is not, heading included",
		_has_heading(zone, DetailFormat.TRANSFER_LABEL_LOCAL)
			and not _has_heading(zone, DetailFormat.TRANSFER_LABEL_ROUTE))
	# Shipments, and nothing pooled: the Local exchange section is not drawn at all.
	h._push_bands(_network(_shipments_only(_busy_crossings())))
	await h._settle()
	await h._save("trade_tab_shipments_only")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	h._assert_band_panel("shipments and nothing pooled: Trade route is drawn and Local exchange is not, heading included",
		_has_heading(zone, DetailFormat.TRANSFER_LABEL_ROUTE)
			and not _has_heading(zone, DetailFormat.TRANSFER_LABEL_LOCAL))

	# ---- 5c. A SHIPMENT THAT CAME BACK -----------------------------------------------------------
	# Cancelled in camp: the export and its equal return in one window, one party. Nothing crossed on
	# the route — no row, no badge, and the Food popover's `⇄ Trade route` nets to nothing.
	h._push_bands(_network(_pooled_only(_busy_crossings()) + _cancelled_shipment()))
	await h._settle()
	await h._save("trade_tab_shipment_cancelled")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	var cancel_food: Array[String] = h._hud._disclosures.food_breakdown_lines(_subject())
	h._assert_band_panel("a shipment cancelled in camp has no route row",
		not _has_heading(zone, DetailFormat.TRANSFER_LABEL_ROUTE)
			and _metas(zone, TradeZoneController.ROW_SHIPMENT_META).is_empty())
	h._assert_band_panel("…and the Food popover shows no `⇄ Trade route` row and no `Brought home` — cargo is not the party's haul",
		not _any_line(cancel_food, DetailFormat.TRANSFER_LABEL_ROUTE)
			and not _any_line(cancel_food, DetailFormat.TRANSFER_LABEL_BROUGHT_HOME))
	# Returned on a LATER turn: no export in this window to net, so it is an import of its own.
	h._push_bands(_network(_pooled_only(_busy_crossings()) + _late_return()))
	await h._settle()
	await h._save("trade_tab_shipment_returned")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	var returned_row := _row(zone, TradeZoneController.ROW_SHIPMENT_META, NAMES[BITTERBROOK])
	h._assert_band_panel("a return with no export in the window lists under Imports as `%s %s … %s`, counted"
			% [HudTradeVocab.RETURN_ARROW, NAMES[BITTERBROOK], HudTradeVocab.RETURNED_SUFFIX],
		returned_row != null and _text_of(returned_row).contains(HudTradeVocab.RETURN_ARROW)
			and _text_of(returned_row).contains(HudTradeVocab.RETURNED_SUFFIX)
			and _text_of(zone).contains(HudTradeVocab.IMPORTS_WORD)
			and _find_all(returned_row, "FactionMark").size() == 1)

	# ---- 5d. AN OPEN LIST WHOSE ROW VANISHES CLOSES ------------------------------------------------
	h._push_bands(_network(_busy_crossings()))
	await h._settle()
	trade.open_list(TradeZoneController.KIND_CAMPS + TradeZoneController.KIND_SCOPE_SEPARATOR + "bone")
	await h._settle()
	await h._settle()
	var was_open := trade.is_list_open()
	h._push_bands(_network(_without_good(_busy_crossings(), "bone")))
	await h._settle()
	await h._settle()
	await h._save("trade_tab_list_anchor_gone")
	h._assert_band_panel("a list whose good no longer moves closes on the re-render (was open %s)" % str(was_open),
		was_open and not trade.is_list_open())

	# ---- 6. THE WIDE SHELL — option (iii) --------------------------------------------------------
	# The BUSIEST turn — eight goods and fifteen shipments, the proposal's own worst case — which is
	# what the strip's body cannot hold at full height.
	await h._pin_canvas(WIDE_CANVAS)
	h._push_bands(_network(_busiest_crossings()))
	panel.set_dock(SIDE_BOTTOM)
	await h._settle()
	await h._save("trade_tab_wide")
	h._assert_shell_is_wide(true, "trade_tab_wide")
	h._assert_band_panel("a band's shell threshold is still the three flanks' %.0f (got %.0f)"
		% [THREE_ZONE_SHELL_MIN_WIDTH, panel.wide_shell_min_width()],
		is_equal_approx(panel.wide_shell_min_width(), THREE_ZONE_SHELL_MIN_WIDTH))
	var parties: Control = panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	h._assert_band_panel("…no Trade flank, and the Trade content rides under Parties",
		not panel._wide_zone_hosts.has(BandCityPanel.ZONE_TRADE)
			and not _section(parties, "TradeSection").is_empty())
	h._assert_band_panel("…and the FULL tier is drawn there whatever the strip's room (the SHORT tier is gone)",
		_has_full_tier(parties)
			and _find_named(parties, "TradeShortTier") == null)
	h._assert_band_panel("…with the three sections under one head, and no Dealings section anywhere",
		_sections_in_order(_section(parties, "TradeSection")))
	h._assert_scroll_only_where_sanctioned()
	await _assert_peoples_rides_under_parties(panel)
	await _reveal(trade, TradeZoneController.ROW_OPENS_META, TradeZoneController.KIND_ROUTE_IN)
	trade.open_list(TradeZoneController.KIND_ROUTE_IN)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_wide_route_list")
	h._assert_band_panel("the folded import row opens every import (%d shipments)" % BUSIEST_IMPORTS,
		_metas(list, TradeZoneController.ROW_SHIPMENT_META).size() == BUSIEST_IMPORTS)
	_assert_hangs_from_its_row("trade_tab_wide_route_list", trade, WANT_EITHER)
	trade.dismiss()

	# ---- 6b. THE CAMPS LIST OFF THE WIDE SECTION'S NETWORK LINE ---------------------------------
	await _reveal(trade, TradeZoneController.ROW_OPENS_META, TradeZoneController.KIND_CAMPS)
	trade.open_list(TradeZoneController.KIND_CAMPS)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_wide_camps")
	_assert_hangs_from_its_row("trade_tab_wide_camps", trade, WANT_EITHER)
	h._assert_band_panel("…and the whole camps list is in it (5 camps)", list.get_child_count() == 5)
	trade.dismiss()

	# ---- 6c. A HOVER CARD OFF A GOOD'S ROW IN THE WIDE SECTION ------------------------------------
	var bone_in_section := _row(_section(parties, "TradeSection"), TradeZoneController.ROW_GOOD_META, "bone")
	await _reveal(trade, TradeZoneController.ROW_GOOD_META, "bone")
	trade.show_hover_for(bone_in_section)
	await h._settle()
	await h._save("trade_tab_wide_hover")
	var hover := trade.hover_card()
	h._assert_band_panel("a good's hover card off the wide section sits beside its row, never over it",
		hover != null and hover.visible and not hover.get_global_rect().intersects(bone_in_section.get_global_rect()))
	hover.dismiss()

	# ---- 6e. THE WIDE SHELL'S SECTION IS THE SAME AFTER A RESIZE -----------------------------------
	h._push_bands(_network(_food_only()))
	await h._settle()
	await h._settle()
	parties = panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	await h._save("trade_tab_wide_full_after_render")
	h._assert_band_panel("the wide shell's Trade section is FULL after a snapshot render",
		_has_full_tier(parties))
	await h._pin_canvas(WIDE_RESIZE_CANVAS)
	await h._settle()
	await h._pin_canvas(WIDE_CANVAS)
	await h._settle()
	await h._settle()
	parties = panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	h._assert_band_panel("…and still FULL, with its three sections, after a resize",
		_has_full_tier(parties)
			and _sections_in_order(_section(parties, "TradeSection")))

	# ---- 6f. THE WIDE SHELL CARRIES THE MERGED SECTIONS, AND TREATY PROPOSALS ON PEOPLES ----------
	await _assert_wide_sections_with_dealings(panel)

	# ---- 6d. EVERY LIST AGAIN, AT A RAISED INTERFACE SCALE -------------------------------------
	# The Options slider's own lever (`ClientSettings.ui_scale` → `UiScaler` → the window's
	# `content_scale_factor`). The same claims, with the side each list opens left to the rule.
	h._apply_ui_scale(h.SCALE_STATE_UI_SCALE)
	await h._pin_canvas(SIDE_CANVAS)
	h._push_bands(_network(_busy_crossings()))
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_TRADE)
	await h._settle()
	await h._settle()
	for kind in [TradeZoneController.KIND_CAMPS,
			TradeZoneController.KIND_CAMPS + TradeZoneController.KIND_SCOPE_SEPARATOR + HudTradeVocab.COMMODITY_FOOD,
			TradeZoneController.KIND_CAMPS + TradeZoneController.KIND_SCOPE_SEPARATOR + "bone"]:
		await _reveal(trade, TradeZoneController.ROW_OPENS_META, kind)
		trade.open_list(kind)
		await h._settle()
		await h._settle()
		var frame := "trade_tab_scaled_%s" % kind.replace(TradeZoneController.KIND_SCOPE_SEPARATOR, "_")
		await h._save(frame)
		_assert_hangs_from_its_row(frame, trade, WANT_EITHER)
		trade.dismiss()
		await h._settle()
	h._push_bands(_network(_many_crossings()))
	await h._settle()
	await _reveal(trade, TradeZoneController.ROW_OPENS_META, TradeZoneController.KIND_ROUTE_IN)
	trade.open_list(TradeZoneController.KIND_ROUTE_IN)
	await h._settle()
	await h._settle()
	await h._save("trade_tab_scaled_more_shipments")
	_assert_hangs_from_its_row("trade_tab_scaled_more_shipments", trade, WANT_EITHER)
	trade.dismiss()
	await h._pin_canvas(WIDE_CANVAS)
	h._push_bands(_network(_busiest_crossings()))
	panel.set_dock(SIDE_BOTTOM)
	panel.set_active_tab(BandCityPanel.ZONE_TRADE)
	await h._settle()
	await h._settle()
	for kind in [TradeZoneController.KIND_ROUTE_IN, TradeZoneController.KIND_ROUTE_OUT,
			TradeZoneController.KIND_CAMPS]:
		await _reveal(trade, TradeZoneController.ROW_OPENS_META, kind)
		trade.open_list(kind)
		await h._settle()
		await h._settle()
		var frame := "trade_tab_scaled_wide_%s" % kind
		await h._save(frame)
		_assert_hangs_from_its_row(frame, trade, WANT_EITHER)
		trade.dismiss()
		await h._settle()
	h._apply_ui_scale(1.0)
	await h._settle()

	# ---- 7. THE TAB IN A STRIP-HEIGHT BODY: IT SCROLLS, IT DOES NOT SHORTEN -----------------------
	await h._pin_canvas(NARROW_BOTTOM_CANVAS)
	panel.set_dock(SIDE_BOTTOM)
	panel.set_active_tab(BandCityPanel.ZONE_TRADE)
	await h._settle()
	await h._save("trade_tab_short")
	h._assert_shell_is_wide(false, "trade_tab_short")
	zone = panel.block_host(BandCityPanel.ZONE_TRADE, null)
	var tab_scroll: ScrollContainer = panel._narrow_scroll
	h._assert_band_panel("a narrow bottom dock's Trade tab draws the FULL tier inside the page's one scroll, which overflows the body",
		_find_named(zone, TradeZoneController.FULL_TIER_NAME) != null and tab_scroll != null
			and tab_scroll.get_v_scroll_bar().max_value - tab_scroll.get_v_scroll_bar().page > 0.0)
	h._assert_zone_content_fits()

	# ---- 8. THE FOOD OUTLOOK CHART EMPTIES WHEN THE RUNWAY SAYS IT DOES ---------------------------
	# The sim's runway carries the band's STEADY pooling term as a standing rate on every step of its walk;
	# the chart walks the same arrivals and must carry it too, or on a pooling turn the dashed
	# `empty` marker lands on a different turn than the `(N turns)` beside it. The fixture's
	# `turns_of_food` is DERIVED here the sim's way (`_sim_runway`), never typed.
	await h._pin_canvas(SIDE_CANVAS)
	panel.set_dock(SIDE_LEFT)
	var pooling_band := _outlook_pooling_band()
	h._push_bands([pooling_band])
	panel.set_active_tab(BandCityPanel.ZONE_BAND)
	await h._settle()
	await h._save("trade_tab_outlook_pooling")
	var band_zone: Control = panel.block_host(BandCityPanel.ZONE_BAND, null)
	var charts := _find_all(band_zone, "FoodOutlookChart")
	# `turns_of_food` is `k + fraction` for the first short meal `k` (0-based), so its whole part IS
	# that meal's index; the chart marks the same meal, counted from now (`empty_turn()` = index + 1).
	var runway_turns := float(pooling_band["turns_of_food"])
	var short_meal := int(floorf(runway_turns))
	var without := _sim_runway(pooling_band, 0.0)
	h._assert_band_panel("precondition: the pooled food moves the runway (%.2f turns with it, %.2f without), so this state tests the term"
			% [runway_turns, without], runway_turns < BandFoodStatus.UNLIMITED_TURNS
			and not is_equal_approx(runway_turns, without))
	h._assert_band_panel("the FOOD OUTLOOK chart marks the meal `turns_of_food` names (meal %d; chart index %s)"
			% [short_meal, str((charts[0] as FoodOutlookChart).empty_turn() - 1) if not charts.is_empty() else "none"],
		charts.size() == 1 and (charts[0] as FoodOutlookChart).empty_turn() - 1 == short_meal)

	# **EVERY COUNT ON THE TAB, AT ONE AND AT TWO** — the pairs themselves, so a count no fixture
	# reaches at 1 (a 1-tile link, a single import) is still claimed.
	var singular_ok := true
	for words in [HudTradeVocab.CAMP_WORDS, HudTradeVocab.TILE_WORDS, HudTradeVocab.RATING_WORDS,
			HudTradeVocab.GOOD_WORDS, HudTradeVocab.SHIPMENT_WORDS, HudTradeVocab.IMPORT_WORDS,
			HudTradeVocab.EXPORT_WORDS, HudTradeVocab.MORE_SHIPMENT_WORDS]:
		var one := HudTradeVocab.count_text(1, words)
		var two := HudTradeVocab.count_text(2, words)
		singular_ok = singular_ok and not one.ends_with("s") and two.ends_with("s") \
			and one.begins_with("1 ") and two.begins_with("2 ")
	h._assert_band_panel("every Trade count reads singular at 1 and plural at 2", singular_ok)

	# Hand the panel back as the run found it.
	if start_canvas == Vector2i.ZERO:
		h._release_canvas_pin()
	else:
		await h._pin_canvas(start_canvas)
	panel.set_dock(SIDE_LEFT)
	panel.set_active_tab(BandCityPanel.ZONE_WORK)
	h._push_bands([h._band_fixture()])
	await h._settle()

## Do the three sections stand under `root` in order -- waiting on an answer, this turn, history? The
## heads are matched case-blind (`zone_head` upper-cases its title).
func _sections_in_order(root: Variant) -> bool:
	var text := _text_of(root).to_lower()
	var waiting := text.find(HudDealingsVocab.HEAD.to_lower())
	var turn := text.find(HudTradeVocab.THIS_TURN_HEAD.to_lower())
	var history := text.find(HudDealingsVocab.HISTORY_HEAD.to_lower())
	return waiting >= 0 and turn > waiting and history > turn

## **SCROLL THE ROW A LIST OPENS FROM INTO VIEW** before the list opens. The tab is a scroll now, so a
## row can sit below the fold of whichever scroll holds it (the Trade tab's own, or the wide shell's
## Parties list), and a popover anchored to a row that is not on screen is placed against nothing.
func _reveal(trade: TradeZoneController, meta: StringName, value: Variant) -> void:
	var column := trade._column
	var row := _find_meta(column, meta, value)
	if row == null:
		return
	var node: Node = row.get_parent()
	while node != null:
		if node is ScrollContainer:
			(node as ScrollContainer).ensure_control_visible(row)
			break
		node = node.get_parent()
	await h._settle()

## **THE POPOVER HANGS FROM ITS ROW** — its top one `POPOVER_GAP` under the row's bottom (or, opened
## upward, its bottom one gap over the row's top), its left edge on the Trade column's and the row
## inside its span. Adjacency, not mere visibility, is the claim: a popover that opened in the middle
## of the map is visible too. `want_above` is `WANT_BELOW` / `WANT_ABOVE`, or `WANT_EITHER` where the
## side is the rule's to pick (the scaled pass, whose geometry differs).
##
## **AND IT IS AS TALL AS ITS CONTENT WHEREVER THE ROOM ALLOWS** — the card's height at least the
## content's, and nothing to scroll. Only a list that genuinely exceeds the room on its side scrolls.
const WANT_BELOW := 0
const WANT_ABOVE := 1
const WANT_EITHER := -1

func _assert_hangs_from_its_row(where: String, trade: TradeZoneController, want_above: Variant) -> void:
	var popover := trade.list_rect()
	var row := trade.anchor_rect()
	var above := trade.list_opened_above()
	var want := int(want_above) if not (want_above is bool) else (WANT_ABOVE if want_above else WANT_BELOW)
	var gap := HudTradeVocab.POPOVER_GAP
	var vertical := absf(popover.end.y + gap - row.position.y) <= ADJACENCY_TOLERANCE if above \
		else absf(popover.position.y - (row.end.y + gap)) <= ADJACENCY_TOLERANCE
	var horizontal := popover.position.x <= row.position.x + ADJACENCY_TOLERANCE \
		and popover.end.x >= row.end.x - ADJACENCY_TOLERANCE
	var side_ok := want == WANT_EITHER or above == (want == WANT_ABOVE)
	h._assert_band_panel("%s: the list opens %s its row (popover %s, row %s)" % [where,
			"ABOVE" if above else "under", str(popover), str(row)],
		trade.is_list_open() and side_ok and vertical and horizontal)
	var content := trade.list_content_height()
	var room := trade.list_room()
	var bar := trade._popover_scroll.get_v_scroll_bar()
	var overflow := bar.max_value - bar.page
	if content <= room + ADJACENCY_TOLERANCE:
		h._assert_band_panel("%s: the content fits its room (%.0f of %.0f), so the card is its full height (%.0f) and nothing scrolls (%.0f to scroll)"
				% [where, content, room, popover.size.y, overflow],
			popover.size.y >= content - ADJACENCY_TOLERANCE and overflow <= ADJACENCY_TOLERANCE)
	else:
		h._assert_band_panel("%s: the content exceeds its room (%.0f of %.0f), so the card fills the room (%.0f) and scrolls"
				% [where, content, room, popover.size.y],
			absf(popover.size.y - room) <= ADJACENCY_TOLERANCE and overflow > 0.0)

## **THE PEOPLES ROSTER ON A WIDE SHELL** (issue #549) — narrow-only like Trade: no Peoples flank,
## the threshold still the three flanks' 1190, and the roster rendered as a section AFTER Trade's at the
## foot of the Parties list, with no scroll of its own. The ties are pushed through the real
## `update_connections` and cleared afterwards, so the frames after this one are the frames before it.
func _assert_peoples_rides_under_parties(panel: BandCityPanel) -> void:
	var ties: Array = []
	for i in PEOPLES_WIDE_TIES:
		ties.append({"observer_band_id": _id(ASHFELL),
			"subject_band_id": _id(PEOPLES_WIDE_ENTITY_BASE + i),
			"subject_name": "%s %d" % [PEOPLES_WIDE_NAME, i + 1],
			"strength": PEOPLES_WIDE_STRENGTH, "first_contact_turn": 1, "last_contact_turn": 1,
			"last_seen_x": POS[ASHFELL].x, "last_seen_y": POS[ASHFELL].y, "last_seen_turn": 1})
	h._hud.update_connections(ties)
	await h._settle()
	await h._save("peoples_wide")
	var parties: Control = panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	var section := _section(parties, HudConnectionsVocab.BLOCK_NAME)
	var trade_section := _section(parties, "TradeSection")
	h._assert_band_panel("no Peoples flank on the wide shell, the threshold still %.0f (got %.0f)"
			% [THREE_ZONE_SHELL_MIN_WIDTH, panel.wide_shell_min_width()],
		not panel._wide_zone_hosts.has(BandCityPanel.ZONE_PEOPLES)
			and is_equal_approx(panel.wide_shell_min_width(), THREE_ZONE_SHELL_MIN_WIDTH))
	h._assert_band_panel("…and the roster rides under Parties, after Trade's section, with every tie (%d)"
			% PEOPLES_WIDE_TIES,
		not section.is_empty() and not trade_section.is_empty()
			and (section[0] as Node).get_parent() == (trade_section[0] as Node).get_parent()
			and (section[0] as Node).get_index() > (trade_section[-1] as Node).get_index()
			and _metas(section, HudConnectionsVocab.ROW_META).size() == PEOPLES_WIDE_TIES)
	var roster_scrolls: Array[Node] = []
	for block in section:
		h._collect_scroll_containers(block, roster_scrolls)
	h._assert_band_panel("…and owns no scroll of its own on the wide shell", roster_scrolls.is_empty())
	h._assert_scroll_only_where_sanctioned()
	h._hud.update_connections([])
	await h._settle()

## **THE WIDE SHELL, WITH DEALINGS AND HISTORY PUSHED** (the dealings merge): the Trade section under
## Parties carries the waiting list, this turn and the history, NO Dealings section stands anywhere
## under Parties, and the Peoples section carries the treaty proposal under its own `Waiting on an
## answer`. Pushed through the real `update_dealings` / `update_trade_history` and cleared afterwards.
func _assert_wide_sections_with_dealings(panel: BandCityPanel) -> void:
	h._push_bands(_network(_busy_crossings()))
	h._hud.update_dealings(_wide_dealings())
	h._hud.update_trade_history(_wide_history())
	h._hud.update_connections(_wide_ties())
	await h._settle()
	await h._settle()
	await h._save("trade_tab_wide_sections")
	var parties: Control = panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	var section := _section(parties, "TradeSection")
	h._assert_band_panel("wide shell: the Trade section carries the waiting list (2 trade items), this turn and the history (3)",
		not section.is_empty() and _sections_in_order(section)
			and _metas(section, HudDealingsVocab.ROW_META).size() == 2
			and _metas(section, HudDealingsVocab.HISTORY_ROW_META).size() >= 3)
	h._assert_band_panel("…the treaty proposal is NOT in the Trade section, it waits in the Peoples section",
		_find_meta(section, HudDealingsVocab.ROW_META, WIDE_TREATY_ID) == null
			and _find_meta(_section(parties, HudConnectionsVocab.BLOCK_NAME), HudDealingsVocab.ROW_META,
				WIDE_TREATY_ID) != null)
	h._assert_band_panel("…and only ONE waiting-list block stands under Parties (no Dealings section)",
		_metas(parties, HudDealingsVocab.ROW_META).size() == 3)
	var section_scrolls: Array[Node] = []
	for block in section:
		h._collect_scroll_containers(block, section_scrolls)
	h._assert_band_panel("…adding no ScrollContainer of its own", section_scrolls.is_empty())
	h._assert_scroll_only_where_sanctioned()
	h._hud.update_dealings([])
	h._hud.update_trade_history([])
	h._hud.update_connections([])
	await h._settle()

func _count_named(node: Node, wanted: String) -> int:
	if node == null:
		return 0
	var count := 1 if String(node.name) == wanted else 0
	for child in node.get_children():
		count += _count_named(child, wanted)
	return count

const WIDE_TREATY_ID := 903
const WIDE_OFFER_ID := 901
const WIDE_REPLY_ID := 902
const WIDE_PEER_ENTITY := 960

func _wide_goods(food: float) -> Dictionary:
	return {"food": food, "fodder": 0.0, "materials": []}

func _wide_dealing(id: int, kind: String, goods_sent: Dictionary, goods_asked: Dictionary) -> Dictionary:
	return {"id": id, "kind": kind, "sender_faction": FOREIGN_FACTION, "sender_band": _id(WIDE_PEER_ENTITY),
		"receiver_faction": HudConst.PLAYER_FACTION_ID, "receiver_band": _id(ASHFELL),
		"goods_sent": goods_sent, "goods_asked": goods_asked, "turns_left": 2,
		"shipper_band": _id(ASHFELL) if kind == HudDealingsVocab.KIND_REPLY else 0, "party_workers": 2,
		"treaty": {"road_rights": kind == HudDealingsVocab.KIND_TREATY_PROPOSAL, "open_borders": false,
			"bundles": []}, "carrier": ""}

func _wide_dealings() -> Array:
	return [
		_wide_dealing(WIDE_OFFER_ID, HudDealingsVocab.KIND_OFFER, _wide_goods(6.0), _wide_goods(0.0)),
		_wide_dealing(WIDE_REPLY_ID, HudDealingsVocab.KIND_REPLY, _wide_goods(8.0), _wide_goods(2.0)),
		_wide_dealing(WIDE_TREATY_ID, HudDealingsVocab.KIND_TREATY_PROPOSAL, _wide_goods(0.0), _wide_goods(0.0)),
	]

func _wide_history() -> Array:
	var rows: Array = []
	var outcomes := [HudDealingsVocab.OUTCOME_EXCHANGED, HudDealingsVocab.OUTCOME_DECLINED,
		HudDealingsVocab.OUTCOME_GIFT_GIVEN]
	for i in outcomes.size():
		rows.append({"turn": 30 + i, "own_band": _id(ASHFELL), "other_faction": FOREIGN_FACTION,
			"other_band": _id(WIDE_PEER_ENTITY), "dealing_id": 0, "outcome": outcomes[i],
			"goods_out": _wide_goods(3.0 + i), "goods_in": _wide_goods(1.0 if i == 0 else 0.0)})
	return rows

func _wide_ties() -> Array:
	return [{"observer_band_id": _id(ASHFELL), "subject_band_id": _id(WIDE_PEER_ENTITY),
		"subject_name": "Reedfolk 1", "strength": PEOPLES_WIDE_STRENGTH, "first_contact_turn": 1,
		"last_contact_turn": 1, "last_seen_x": POS[ASHFELL].x, "last_seen_y": POS[ASHFELL].y,
		"last_seen_turn": 1}]

# ---- FIXTURES ------------------------------------------------------------------------------------

func _id(entity: int) -> int:
	return entity + BandFx.FIXTURE_BAND_ID_OFFSET

## The five camps, with `subject_crossings` on Ashfell and each member's own pooled food.
func _network(subject_crossings: Array) -> Array:
	var food_nets := {
		BARROWMERE: -FOOD_BARROW_OUT, BITTERBROOK: -FOOD_BITTER_OUT, ALDERFEN: 0.0, EMBERLY: 0.0,
	}
	if subject_crossings.is_empty():
		food_nets = {BARROWMERE: 0.0, BITTERBROOK: 0.0, ALDERFEN: 0.0, EMBERLY: 0.0}
	var links := {
		ASHFELL: [[BARROWMERE, 2, RUNG_PATH], [BITTERBROOK, 4, RUNG_TRAIL], [ALDERFEN, 5, ""]],
		BARROWMERE: [[ASHFELL, 2, RUNG_PATH], [EMBERLY, 3, RUNG_DIRT]],
		BITTERBROOK: [[ASHFELL, 4, RUNG_TRAIL]],
		ALDERFEN: [[ASHFELL, 5, ""]],
		EMBERLY: [[BARROWMERE, 3, RUNG_DIRT]],
	}
	var bands: Array = []
	for entity in [ASHFELL, BARROWMERE, BITTERBROOK, ALDERFEN, EMBERLY]:
		var band: Dictionary = h._band_fixture()
		band["entity"] = entity
		band["name"] = NAMES[entity]
		band["id"] = NAMES[entity]
		var at: Vector2i = POS[entity]
		band["pos"] = [at.x, at.y]
		band["current_x"] = at.x
		band["current_y"] = at.y
		band[HudTradeVocab.NETWORK_ID_KEY] = NETWORK_ID
		band[HudTradeVocab.NETWORK_SPAN_KEY] = NETWORK_SPAN
		var own_links: Array = []
		for link in links[entity]:
			own_links.append({HudTradeVocab.LINK_BAND_ID: _id(int(link[0])),
				HudTradeVocab.LINK_DISTANCE: int(link[1]), HudTradeVocab.LINK_RUNG_ID: String(link[2])})
		band[HudTradeVocab.POOLING_LINKS_KEY] = own_links
		if entity == ASHFELL:
			band[HudTradeVocab.CROSSINGS_KEY] = subject_crossings
		else:
			var net := float(food_nets[entity])
			var own: Array = [] if TradeLedger.is_even(net) else [
				BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD,
					HudTradeVocab.DIRECTION_IN if net > 0.0 else HudTradeVocab.DIRECTION_OUT,
					HudTradeVocab.CAUSE_POOLED, absf(net))]
			# Barrowmere is the ONE other camp that moved bone — the count-of-one case.
			if entity == BARROWMERE and not subject_crossings.is_empty():
				own.append(_x("bone", HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_POOLED,
					BARROWMERE_BONE_OUT, [_reading("density", "good"), _reading("length", "fair")]))
			band[HudTradeVocab.CROSSINGS_KEY] = own
		bands.append(band)
	return bands

func _reading(axis: String, band_name: String) -> Dictionary:
	return {"axis": axis, "value": 0.5, "band_name": band_name}

func _busy_crossings() -> Array:
	var bone_good := [_reading("density", "good"), _reading("length", "fair")]
	var bone_fair := [_reading("density", "fair"), _reading("length", "fair")]
	var bone_excellent := [_reading("density", "excellent"), _reading("length", "good")]
	var hide_tough := [_reading("toughness", "excellent"), _reading("suppleness", "good")]
	var wood_hard := [_reading("hardness", "good"), _reading("pliancy", "fair")]
	return [
		_x(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, FOOD_POOLED_IN),
		_x(HudTradeVocab.COMMODITY_FODDER, HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_POOLED,
			FODDER_POOLED_OUT),
		_x("bone", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, BONE_GOOD_IN, bone_good),
		_x("bone", HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_POOLED, BONE_FAIR_OUT, bone_fair),
		_x("bone", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, BONE_EXCELLENT_IN, bone_excellent),
		_x("hide", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, HIDE_POOLED_IN, hide_tough),
		# A foreign people's party, landing hide and bone.
		BandFx.transfer_crossing("hide", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_SHIPMENT_IN,
			HIDE_SHIPPED_IN, hide_tough, DUSKWATER_ID, DUSKWATER_NAME, FOREIGN_FACTION, IMPORT_PARTY),
		BandFx.transfer_crossing("bone", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_SHIPMENT_IN,
			BONE_SHIPPED_IN, bone_good, DUSKWATER_ID, DUSKWATER_NAME, FOREIGN_FACTION, IMPORT_PARTY),
		# Our own shipment out, food and wood.
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_OUT,
			HudTradeVocab.CAUSE_SHIPMENT_OUT, FOOD_SHIPPED_OUT, [], _id(BITTERBROOK), NAMES[BITTERBROOK],
			HudConst.PLAYER_FACTION_ID, EXPORT_PARTY),
		BandFx.transfer_crossing("wood", HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_SHIPMENT_OUT,
			WOOD_SHIPPED_OUT, wood_hard, _id(BITTERBROOK), NAMES[BITTERBROOK],
			HudConst.PLAYER_FACTION_ID, EXPORT_PARTY),
		# ⛔ NOT TRADE — a hunt's haul home and a split's dowry. The tab must not show either.
		_x(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_PARTY_HOME,
			FOOD_PARTY_HOME),
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_OUT,
			HudTradeVocab.CAUSE_DOWRY_OUT, FOOD_DOWRY_OUT, [], _id(EMBERLY), NAMES[EMBERLY]),
	]

## The busy turn's local arm, with SIX imports from six parties — past the fold trigger.
func _many_crossings() -> Array:
	var list: Array = []
	for crossing in _busy_crossings():
		if TradeLedger.is_pooled(crossing):
			list.append(crossing)
	for i in range(MANY_IMPORTS):
		list.append(BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_IN,
			HudTradeVocab.CAUSE_SHIPMENT_IN, MANY_IMPORT_AMOUNT_STEP * (i + 1), [],
			DUSKWATER_ID + i, "%s %d" % [DUSKWATER_NAME, i + 1], FOREIGN_FACTION,
			MANY_IMPORT_BASE_PARTY + i))
	return list

## The busy turn's local arm plus four more goods, and fifteen shipments — seven in, eight out, to
## and from a mix of our own people and a foreign one.
func _busiest_crossings() -> Array:
	var list: Array = []
	for crossing in _busy_crossings():
		if TradeLedger.is_pooled(crossing):
			list.append(crossing)
	for good in BUSIEST_EXTRA_GOODS:
		list.append(_x(good, HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, BUSIEST_EXTRA_AMOUNT,
			[_reading("grade", "fair")]))
	for i in range(BUSIEST_IMPORTS + BUSIEST_EXPORTS):
		var inbound := i < BUSIEST_IMPORTS
		var foreign := i % 2 == 0
		list.append(BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD,
			HudTradeVocab.DIRECTION_IN if inbound else HudTradeVocab.DIRECTION_OUT,
			HudTradeVocab.CAUSE_SHIPMENT_IN if inbound else HudTradeVocab.CAUSE_SHIPMENT_OUT,
			BUSIEST_AMOUNT_STEP * (i + 1), [], DUSKWATER_ID + i, "%s %d" % [DUSKWATER_NAME, i + 1],
			FOREIGN_FACTION if foreign else HudConst.PLAYER_FACTION_ID, BUSIEST_BASE_PARTY + i))
	return list

## Two pooled piles that each net under the readout's one decimal — moved, but nothing to show.
func _even_only_crossings() -> Array:
	return [
		_x("hide", HudTradeVocab.DIRECTION_IN, HudTradeVocab.CAUSE_POOLED, HIDE_POOLED_IN,
			[_reading("toughness", "fair"), _reading("suppleness", "fair")]),
		_x(HudTradeVocab.COMMODITY_FODDER, HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_POOLED,
			HIDE_POOLED_IN),
	]

## A shipment loaded and cancelled in camp in one window: the export and its equal return, one party.
func _cancelled_shipment() -> Array:
	return [
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_OUT,
			HudTradeVocab.CAUSE_SHIPMENT_OUT, CANCEL_FOOD, [], _id(BITTERBROOK), NAMES[BITTERBROOK],
			HudConst.PLAYER_FACTION_ID, CANCEL_PARTY),
		BandFx.transfer_crossing(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_IN,
			HudTradeVocab.CAUSE_SHIPMENT_RETURNED, CANCEL_FOOD, [], _id(BITTERBROOK), NAMES[BITTERBROOK],
			HudConst.PLAYER_FACTION_ID, CANCEL_PARTY),
	]

## Cargo returning on a later turn than it left — no export in this window to net against.
func _late_return() -> Array:
	return [BandFx.transfer_crossing("hide", HudTradeVocab.DIRECTION_IN,
		HudTradeVocab.CAUSE_SHIPMENT_RETURNED, RETURN_HIDE,
		[_reading("toughness", "good"), _reading("suppleness", "fair")], _id(BITTERBROOK),
		NAMES[BITTERBROOK], HudConst.PLAYER_FACTION_ID, RETURN_PARTY)]

## The busy turn's pooled food alone — a Trade section short enough for the FULL tier anywhere.
func _food_only() -> Array:
	var out: Array = []
	for x in _busy_crossings():
		if TradeLedger.is_pooled(x) and TradeLedger.commodity_of(x) == HudTradeVocab.COMMODITY_FOOD:
			out.append(x)
	return out

func _without_good(list: Array, commodity: String) -> Array:
	return list.filter(func(x): return TradeLedger.commodity_of(x) != commodity)

func _any_line(lines: Array, needle: String) -> bool:
	for line in lines:
		if String(line).contains(needle):
			return true
	return false

func _pooled_only(list: Array) -> Array:
	return list.filter(func(x): return TradeLedger.is_pooled(x))

func _shipments_only(list: Array) -> Array:
	return list.filter(func(x): return TradeLedger.is_shipment(x))

## Does `node` draw a section head for `label` (`HudWidgets.zone_head` upper-cases its title)?
func _has_heading(node: Node, label: String) -> bool:
	return _text_of(node).contains(label.to_upper())

## **THE SIM'S RUNWAY, TRANSCRIBED** (`snapshot::population::meal_first_runway`, the
## `MealOrder::BeforeIncome` arm): `k + max(available_k, 0) / need` for the first meal `k` (0-based)
## that comes up short, where `available_k` is the store after that turn's pooling. Walked over the
## merged arrivals first — pool, check the meal, eat, then the take lands — and, if the store survives
## the schedule, the same arithmetic in closed form on the steady income from the current larder
## (`net = need − income − pooled`; the first short meal is `⌊(larder + pooled − need) / net⌋ + 1`, or
## `0` when even the first is short). `net ≤ 0` never runs short. The drain is the fixture's
## `food_need`, the sim's demand.
func _sim_runway(band: Dictionary, standing_net: float) -> float:
	var larder := DetailFormat.band_provisions(band)
	var drain := DetailFormat.band_food_need(band)
	if drain <= 0.0:
		return BandFoodStatus.UNLIMITED_TURNS
	var arrivals := DetailFormat.merged_arrival_schedule(band)
	var food := larder
	for i in range(arrivals.size()):
		food += standing_net
		if food < drain:
			return minf(float(i) + maxf(food, 0.0) / drain, BandFoodStatus.UNLIMITED_TURNS)
		food = food - drain + arrivals[i]
	var net_drain := drain - (DetailFormat.band_food_income(band) + standing_net)
	if net_drain <= 0.0:
		return BandFoodStatus.UNLIMITED_TURNS
	var first_meal := larder + standing_net
	var short_meal := 0.0 if first_meal < drain else floorf((first_meal - drain) / net_drain) + 1.0
	var available := maxf(first_meal - short_meal * net_drain, 0.0)
	return minf(short_meal + available / drain, BandFoodStatus.UNLIMITED_TURNS)

## The harness's arrivals band (a net-POSITIVE larder on its own) pooling food AWAY this turn, enough
## that its larder now empties inside the horizon — with `turns_of_food` derived the sim's way.
func _outlook_pooling_band() -> Dictionary:
	var band: Dictionary = h._arrivals_band_fixture()
	band[DetailFormat.TRANSFER_LOCAL_SENT_TURN_KEY] = OUTLOOK_POOLED_OUT
	band[HudTradeVocab.CROSSINGS_KEY] = [
		_x(HudTradeVocab.COMMODITY_FOOD, HudTradeVocab.DIRECTION_OUT, HudTradeVocab.CAUSE_POOLED,
			OUTLOOK_POOLED_OUT)]
	band["pooling_steady_net"] = -OUTLOOK_POOLED_OUT
	band["turns_of_food"] = _sim_runway(band, DetailFormat.band_pooling_steady_net(band))
	return band

func _x(commodity: String, direction: int, cause: int, amount: float, readings: Array = []) -> Dictionary:
	return BandFx.transfer_crossing(commodity, direction, cause, amount, readings)

func _subject() -> Dictionary:
	return h._hud._band_labor.panel_band()

func _rung_catalog() -> Array:
	return [
		{"rung_key": RUNG_PATH, "order": 1, "display_name": "Path",
			"friction_multiplier": 1.0, "holds_link_to_tiles": 0},
		{"rung_key": RUNG_TRAIL, "order": 2, "display_name": "Trail",
			"friction_multiplier": 0.85, "holds_link_to_tiles": 6},
		{"rung_key": RUNG_DIRT, "order": 3, "display_name": "Dirt Road",
			"friction_multiplier": 0.6, "holds_link_to_tiles": 10},
		{"rung_key": RUNG_PAVED, "order": 4, "display_name": "Paved Road",
			"friction_multiplier": 0.35, "holds_link_to_tiles": 16},
	]

# ---- NODE QUERIES --------------------------------------------------------------------------------

## The blocks of one named section of a flow zone: the wide shell flattens each section into row blocks of the zone's flow, each
## tagged with the section it came from.
func _section(zone: Node, section_name: String) -> Array:
	var out: Array = []
	if zone == null:
		return out
	for block in zone.get_children():
		if block.has_meta(HudWidgets.FLOW_SECTION_META) and String(block.get_meta(HudWidgets.FLOW_SECTION_META)) == section_name:
			out.append(block)
	return out

## Is the Trade section's FULL tier drawn -- the `This turn` head and its content stand in it?
func _has_full_tier(zone: Node) -> bool:
	return _text_of(_section(zone, "TradeSection")).to_lower().contains(HudTradeVocab.THIS_TURN_HEAD.to_lower())

func _find_named(node: Node, wanted: String) -> Node:
	if node == null:
		return null
	if String(node.name) == wanted:
		return node
	for child in node.get_children():
		var found := _find_named(child, wanted)
		if found != null:
			return found
	return null

func _find_all(node: Node, class_name_wanted: String) -> Array:
	var out: Array = []
	if node == null:
		return out
	if node.get_script() != null and node.get_script().get_global_name() == class_name_wanted:
		out.append(node)
	for child in node.get_children():
		out.append_array(_find_all(child, class_name_wanted))
	return out

## Every value of `meta` in tree order under `node`.
func _metas(node: Variant, meta: StringName) -> Array:
	var out: Array = []
	if node is Array:
		for each in node:
			out.append_array(_metas(each, meta))
		return out
	if node == null:
		return out
	if node.has_meta(meta):
		out.append(node.get_meta(meta))
	for child in node.get_children():
		out.append_array(_metas(child, meta))
	return out

func _find_meta(node: Variant, meta: StringName, value: Variant) -> Control:
	if node is Array:
		for each in node:
			var hit := _find_meta(each, meta, value)
			if hit != null:
				return hit
		return null
	if node == null:
		return null
	if node.has_meta(meta) and node.get_meta(meta) == value:
		return node as Control
	for child in node.get_children():
		var found := _find_meta(child, meta, value)
		if found != null:
			return found
	return null

func _row(node: Variant, meta: StringName, value: Variant) -> Control:
	return _find_meta(node, meta, value)

func _row_text(node: Node, meta: StringName, value: Variant) -> String:
	return _text_of(_row(node, meta, value))

## Every Label / Button face under `node`, joined — what the frame says in words.
func _text_of(node: Variant) -> String:
	if node is Array:
		var joined: Array[String] = []
		for each in node:
			joined.append(_text_of(each))
		return " ".join(joined)
	if node == null:
		return ""
	var parts: Array[String] = []
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button:
		parts.append((node as Button).text)
	for child in node.get_children():
		parts.append(_text_of(child))
	return " ".join(parts)
