class_name ProductionFlowBar
extends Control

## **ONE SPLIT BAR OF A GOOD'S MADE OR USED**: a segment per source, each with its source and amount on hover.
## `scale_total` is the amount the full width stands for, shared by the two bars, so their lengths compare.

var _segments: Array[ColorRect] = []
var _amounts: Array[float] = []
var _scale_total: float

func _init(by_source: Dictionary, scale_total: float) -> void:
	_scale_total = scale_total
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(HudProductionVocab.FLOW_BAR_MIN_WIDTH, HudProductionVocab.FLOW_BAR_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for source in HudProductionVocab.FLOW_SOURCES:
		if not by_source.has(source):
			continue
		var segment := ColorRect.new()
		segment.color = HudProductionVocab.flow_color(source)
		segment.tooltip_text = HudProductionVocab.FLOW_TIP_FORMAT % [HudProductionVocab.FLOW_SOURCE_NAMES[source],
			ProductionWidgets.amount_text(float(by_source[source]))]
		segment.set_meta(HudProductionVocab.FLOW_SEGMENT_META, source)
		add_child(segment)
		_segments.append(segment)
		_amounts.append(float(by_source[source]))

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_lay_out()

func _lay_out() -> void:
	var left := 0.0
	for index in range(_segments.size()):
		var width := size.x * _amounts[index] / _scale_total
		var gap := HudProductionVocab.FLOW_SEGMENT_GAP if index < _segments.size() - 1 else 0.0
		_segments[index].position = Vector2(left, 0.0)
		_segments[index].size = Vector2(maxf(width - gap, HudProductionVocab.FLOW_SEGMENT_MIN_WIDTH), size.y)
		left += width
