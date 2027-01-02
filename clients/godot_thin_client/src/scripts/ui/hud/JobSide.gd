class_name JobSide
extends RefCounted

## What every reading and sending part of a job holds: the state models and collaborators, the same
## instances `Hud` holds. `DrawerComposeController` makes the parts and hands these in.

var _compose: ComposeState = null
var _band_labor: HudBandLaborState = null
var _selection: HudSelectionState = null
## Read for the player's knowledge and the rung catalogs.
var _topbar: FactionReadouts = null
## Read for `tile_contents_unseen`: a redacted hex offers no forage job.
var _selectioncard: SelectionCardController = null
var _bandpanel: BandPanelController = null
var _orders: BandOrdersController = null
var _supply: SupplyController = null
var _forecast_query: ForecastQuery = null
var _herd_label_for_id_fn: Callable

func attach(compose: ComposeState, band_labor: HudBandLaborState, selection: HudSelectionState,
        topbar: FactionReadouts, selectioncard: SelectionCardController,
        herd_label_for_id: Callable) -> void:
    _compose = compose
    _band_labor = band_labor
    _selection = selection
    _topbar = topbar
    _selectioncard = selectioncard
    _herd_label_for_id_fn = herd_label_for_id

func set_forecast_query(query: ForecastQuery) -> void:
    _forecast_query = query

func set_band_orders(orders: BandOrdersController) -> void:
    _orders = orders

func set_band_panel(band_panel: BandPanelController) -> void:
    _bandpanel = band_panel

func set_supply(controller: SupplyController) -> void:
    _supply = controller
