class_name DrawerComposeController
extends RefCounted

## The wiring of a job's two halves: one `JobReads*` part per kind of source, and `JobOrders` for what
## is sent. It holds no logic; a caller asks the part.
##
## Two callables go back to `Hud`, which has other callers of each: `resolve_assign_band` (the acting
## band) and `emit_assign_labor` (the command, its optimistic pending write and what follows).

var reads := JobReads.new()
var hunt := JobReadsHunt.new()
var forage := JobReadsForage.new()
var deposit := JobReadsDeposit.new()
var road := JobReadsRoad.new()
var tile := JobReadsTile.new()
var orders := JobOrders.new()

func _init(compose: ComposeState, band_labor: HudBandLaborState, selection: HudSelectionState,
        topbar: FactionReadouts, selectioncard: SelectionCardController,
        resolve_assign_band: Callable, herd_label_for_id: Callable, emit_assign_labor: Callable) -> void:
    for part in _parts():
        part.attach(compose, band_labor, selection, topbar, selectioncard, herd_label_for_id)
    reads.resolve_assign_band_fn = resolve_assign_band
    orders.emit_assign_labor_fn = emit_assign_labor
    hunt.link(reads)
    forage.link(reads)
    deposit.link(reads)
    road.link(reads)
    tile.link(reads)
    orders.link(deposit, forage, hunt, reads, road, tile)

func _parts() -> Array[JobSide]:
    return [reads, hunt, forage, deposit, road, tile, orders]

func set_forecast_query(query: ForecastQuery) -> void:
    for part in _parts():
        part.set_forecast_query(query)

func set_band_orders(band_orders: BandOrdersController) -> void:
    for part in _parts():
        part.set_band_orders(band_orders)

func set_band_panel(band_panel: BandPanelController) -> void:
    for part in _parts():
        part.set_band_panel(band_panel)

func set_supply(controller: SupplyController) -> void:
    for part in _parts():
        part.set_supply(controller)
