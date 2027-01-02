class_name OverlayChoice
extends RefCounted

## **Which overlay the player is holding.** Every surface that picks one writes here; the map is told
## from here. A snapshot clears the map's channel, so the choice is said again after each ingest, and
## a channel set by anyone else is adopted.

signal changed

var selected_key := OverlayChannels.NO_OVERLAY_KEY
## The legend the map last published.
var legend: Dictionary = {}
var _view: MapView = null
var _syncing := false


func _init(view: MapView) -> void:
	_view = view
	view.overlay_channels_ingested.connect(_reassert)
	view.overlay_legend_changed.connect(_adopt)


func roster() -> Array[Dictionary]:
	return OverlayChannels.roster(_view)


## The player's press: paint it.
func pick(key: String) -> void:
	selected_key = key
	_apply()
	changed.emit()


func _apply() -> void:
	_syncing = true
	_view.set_overlay_channel(selected_key)
	_syncing = false
	selected_key = _view.active_overlay_key


func _reassert() -> void:
	var offered := false
	for row in roster():
		offered = offered or String(row.get("key", "")) == selected_key
	if not offered:
		selected_key = OverlayChannels.NO_OVERLAY_KEY
	# The legend the snapshot publishes next says it changed.
	_apply()


func _adopt(published: Dictionary) -> void:
	legend = published
	if not _syncing:
		selected_key = _view.active_overlay_key
		changed.emit()
