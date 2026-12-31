class_name DockRowController
extends RefCounted

## Reflows the HUD's corner chrome (nav cluster + turn cluster) INTO the Band/City panel's reserved row
## whenever that panel docks to the bottom edge (issue #324).
##
## WHY IT EXISTS: the corner stands above whatever is reserved along the bottom, so a bottom-docked
## panel would push the small map and the orb up over the map. The panel's row has room for them.
##
## **THE CHROME SPLITS TO THE ROW'S TWO ENDS WHERE THERE IS ROOM FOR IT** (nav cluster at the LEADING
## end, turn cluster at the TRAILING end) and otherwise stacks in ONE column at the trailing end, nav
## above turn. `BandCityPanel._rail_split` picks; see `band-city-panel.md`.
##
## `RAIL_SLOT_TOP` takes the nav cluster and `RAIL_SLOT_BOTTOM` the turn cluster, and the panel moves
## the slot HOST between its two islands with the parked cluster still inside it.
##
## OWNERSHIP: the HUD owns the chrome NODES and this controller does all the reparenting; the panel
## owns only the empty rail SLOTS it parks them into. That is the exact opposite of `set_zones`, which
## takes ownership of (and frees) what it is handed — do NOT "unify" the two.

## The dock edges the chrome relocates for. **BOTTOM ONLY** (issue #377): a top dock does not move the
## corner, and a vertical dock is a `PANEL_WIDTH` strip with no room beside its zones.
const REFLOW_EDGES: Array[int] = [SIDE_BOTTOM]
## What the card's own vertical chrome costs, folded into the fit gate — see `_required_height`. Read off
## the panel's public consts rather than duplicated, so the two cannot drift.
const CARD_CHROME_V := 2.0 * (float(BandCityPanel.PANEL_CONTENT_MARGIN_V) + BandCityPanel.PANEL_BORDER_WIDTH)

var _corner: Control = null
var _nav: Control = null
var _turn: Control = null
var _panel: BandCityPanel = null
## Where each cluster LIVES when it is in the corner: `[{node, parent, index, anchors, offsets, flags}]`,
## captured before any reflow so the return is exact. A preset applied on park must not leak into the
## un-reflowed layout, so the anchors/offsets/size-flags travel with the parent + child index.
var _home: Array = []
## True while the chrome is parked in the panel's rails. Guards both transitions, so repeated `apply`
## calls with the same verdict are no-ops.
var _is_reflowed: bool = false

func _init(corner: Control, nav_backing: Control, turn_cluster: Control) -> void:
	_corner = corner
	_nav = nav_backing
	_turn = turn_cluster
	for cluster in [_nav, _turn]:
		_capture_home(cluster)
	# The minimap's width AND height are a function of the map's grid aspect
	# (`MinimapPanel.resize_to_aspect` scales `embedded_height × aspect`, clamped into
	# [min_width, max_width]), so the nav cluster's minimum CHANGES on a new map. While reflowed,
	# re-declare the rail width whenever either cluster's minimum moves. Connected once,
	# `is_connected`-guarded; `BandCityPanel.set_rail_widths` no-ops on an unchanged pair, so this
	# cannot churn. The stack's HEIGHT needs no push — the slot containers read their own child's
	# minimum, so the column re-centres itself.
	for cluster in [_nav, _turn]:
		if cluster != null and not cluster.minimum_size_changed.is_connected(_push_rail_width):
			cluster.minimum_size_changed.connect(_push_rail_width)

## Injected by `Hud.set_band_city_panel`, the same seam `BandPanelController` is handed the panel
## through. A null panel means "never reflow".
func set_panel(panel: BandCityPanel) -> void:
	_panel = panel

## React to the Band/City panel's reservation. `edge` is a Godot Side const; `size` is the reserved
## cross-axis size (0 when hidden, `COLLAPSED_SIZE` when railed).
func apply(edge: int, size: float) -> void:
	var wants_reflow := parks_for(edge, size)
	if wants_reflow == _is_reflowed:
		return
	if wants_reflow:
		_park()
	else:
		_restore()

## **WILL the chrome park for this (edge, size)?** `apply`'s own verdict, exposed as a pure function so
## `Main.band_dock_overlays_hud` can ask it BEFORE the reflow has happened — the two are separate
## listeners on the same `reservation_changed`, and `Main`'s runs first, so a state read (`_is_reflowed`)
## would answer for the previous reservation. Being a function of (edge, size) and the chrome's own
## minimums, it gives both callers the same answer whichever order they arrive in.
##
## It is what makes the HUD's bottom-edge yield honest: the strip is only free of HUD furniture once the
## chrome has moved into the card's rail. A panel collapsed to its 46px rail, a hidden one, and a window
## too short for the stack all decline here, and in every one of them the corner keeps its chrome.
func parks_for(edge: int, size: float) -> bool:
	return _panel != null and REFLOW_EDGES.has(edge) and size >= _required_height()

## The rail width this controller WOULD declare at that verdict — `_push_rail_width`'s number, answered
## before it is pushed, and 0 when the chrome stays home (which is what `_restore` declares). Read by
## `Main.band_dock_overlays_hud` for the same order-independence reason as `parks_for`.
func rail_width_for(edge: int, size: float) -> float:
	return _measured_rail_width() if parks_for(edge, size) else 0.0

## The chrome only fits if the reserved strip can hold the whole STACK — both clusters plus the gap
## between them plus the card's own vertical chrome. This ONE test covers every case that must fall back
## to the stacked layout — the panel collapsed to its rail (46px), the panel hidden (0), and a window
## short enough that `MAX_WIDE_HEIGHT_FRACTION` clamps the strip below the chrome — so none of them
## needs its own branch. It measures a COLUMN now rather than the taller of two side-by-side rails.
## `CARD_CHROME_V` is in it deliberately: the gate is compared against the RESERVED cross-axis size,
## which includes the card's border + content margins, so leaving it out would pass a strip whose
## interior cannot actually hold the stack (a short window is exactly the case being tested).
func _required_height() -> float:
	var nav_height := 0.0 if _nav == null else _nav.get_combined_minimum_size().y
	var turn_height := 0.0 if _turn == null else _turn.get_combined_minimum_size().y
	return nav_height + turn_height + float(BandCityPanel.RAIL_SLOT_SEPARATION) + CARD_CHROME_V

## Park the chrome into the panel's rails and hide the corner it leaves empty.
func _park() -> void:
	_is_reflowed = true
	# Declare the width FIRST, so the rail is sized and visible before its clusters arrive.
	_push_rail_width()
	_move_into(_nav, _panel.rail_slot_host(BandCityPanel.RAIL_SLOT_TOP))
	_move_into(_turn, _panel.rail_slot_host(BandCityPanel.RAIL_SLOT_BOTTOM))
	if _corner != null:
		_corner.visible = false

## Hand the chrome back to the corner, exactly where the scene authored it.
func _restore() -> void:
	_is_reflowed = false
	# Retire the rail FIRST, so the panel re-chooses its shell against the full row before the clusters
	# leave (and the rail is hidden and zero-width when they do).
	if _panel != null:
		_panel.set_rail_widths(0.0, 0.0)
	for entry_variant in _home:
		var entry: Dictionary = entry_variant
		_move_home(entry)
	if _corner != null:
		_corner.visible = true

## Declare BOTH clusters' widths. The HUD owns the chrome, so the HUD is what measures it — the panel
## only ever stores what it is told, and it is the panel that decides whether the two go to opposite
## ends or into one column (`BandCityPanel._rail_split`). Declaring the PAIR rather than the `max` is
## what makes that decision possible without the panel measuring anything. Also the
## `minimum_size_changed` handler (a new map resizes the minimap), and a no-op unless the chrome is
## actually parked.
func _push_rail_width() -> void:
	if not _is_reflowed or _panel == null:
		return
	_panel.set_rail_widths(_cluster_width(_nav), _cluster_width(_turn))

## One cluster's declared minimum width, or 0 when it is absent.
func _cluster_width(cluster: Control) -> float:
	return 0.0 if cluster == null else cluster.get_combined_minimum_size().x

## The STACKED arrangement's rail width — the wider of the two clusters.
##
## ⛔ **IT IS THE STACKED FIGURE EVEN WHERE THE ROW SPLITS, AND THAT IS SOUND RATHER THAN STALE.** Its
## one reader is `rail_width_for`, which feeds `BandCityPanel.affords_wide_shell_with_bounds` — a
## question about whether the card can still stand in its three-zone shell. The stacked span is the
## SMALLER of the two arrangements, and the panel splits only where the LARGER one still clears
## `wide_shell_min_width()`; so wherever this predicate answers "affords", the arrangement the panel
## actually picks affords it too. Reporting the split total here would make the predicate refuse the
## HUD's yield on windows where the panel would simply have stacked instead.
func _measured_rail_width() -> float:
	return maxf(_cluster_width(_nav), _cluster_width(_turn))

## Reparent a cluster into its rail slot. **No anchors, offsets or presets are written here, and that is
## the point**: a slot is a `MarginContainer`, so it lays the cluster out and the panel's
## `ALIGNMENT_CENTER` stack centres the pair in the strip. `PRESET_FULL_RECT` would stretch the cluster
## over the whole slot, and the tempting `set_anchors_and_offsets_preset(PRESET_HCENTER_WIDE)` silently
## does NOT centre a plain `Control` — see `BandCityPanel._build_rail`'s note 3 for the measured proof.
## The park DOES overwrite the cluster's size flags (to centre it across a column wider than it is), so
## `_home` captures and restores them.
func _move_into(cluster: Control, host: Control) -> void:
	if cluster == null or host == null:
		return
	var parent := cluster.get_parent()
	if parent == host:
		return
	if parent != null:
		parent.remove_child(cluster)
	host.add_child(cluster)
	# The small layout hides the nav cluster while its panel is open; a parked one is always seen.
	cluster.visible = true
	cluster.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	cluster.size_flags_vertical = Control.SIZE_SHRINK_CENTER

## Record where a cluster lives in the corner, plus the layout properties a park
## overwrites, so `_restore` is exact rather than approximate.
func _capture_home(cluster: Control) -> void:
	if cluster == null or cluster.get_parent() == null:
		return
	_home.append({
		"node": cluster,
		"parent": cluster.get_parent(),
		"index": cluster.get_index(),
		"anchors": [cluster.anchor_left, cluster.anchor_top, cluster.anchor_right, cluster.anchor_bottom],
		"offsets": [cluster.offset_left, cluster.offset_top, cluster.offset_right, cluster.offset_bottom],
		"flags": [cluster.size_flags_horizontal, cluster.size_flags_vertical],
	})

## Put one cluster back at its authored parent + child INDEX and restore the layout properties the
## park preset overwrote. `_home` is captured in the corner's child order, so replaying it in order lands
## every cluster at the index the scene gave it.
func _move_home(entry: Dictionary) -> void:
	var cluster: Control = entry["node"]
	var parent: Node = entry["parent"]
	if cluster == null or parent == null:
		return
	var current := cluster.get_parent()
	if current != parent:
		if current != null:
			current.remove_child(cluster)
		parent.add_child(cluster)
	parent.move_child(cluster, int(entry["index"]))
	var anchors: Array = entry["anchors"]
	cluster.anchor_left = anchors[0]
	cluster.anchor_top = anchors[1]
	cluster.anchor_right = anchors[2]
	cluster.anchor_bottom = anchors[3]
	var offsets: Array = entry["offsets"]
	cluster.offset_left = offsets[0]
	cluster.offset_top = offsets[1]
	cluster.offset_right = offsets[2]
	cluster.offset_bottom = offsets[3]
	var flags: Array = entry["flags"]
	cluster.size_flags_horizontal = flags[0]
	cluster.size_flags_vertical = flags[1]
