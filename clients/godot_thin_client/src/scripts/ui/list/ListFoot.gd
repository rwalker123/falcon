class_name ListFoot
extends HBoxContainer

## **The foot of every page**: `Production` and `Knowledge`, and the word `new` beside the second while a
## discovery has not been seen.

signal production_pressed
signal knowledge_pressed

const PRODUCTION_WORD := "Production"
const KNOWLEDGE_WORD := "Knowledge"
const NEW_WORD := "new"
const NEW_TIP_FORMAT := "%d new"
const SEPARATION := 28
const NEW_SEPARATION := 6

var _new: Label = null
var _new_count := 0


func _init() -> void:
	name = "ListFoot"
	theme = LookStyle.theme()
	add_theme_constant_override("separation", SEPARATION)
	var production := LookStyle.link(PRODUCTION_WORD, func() -> void: production_pressed.emit())
	production.name = "ProductionLink"
	production.tooltip_text = HudProductionVocab.LAUNCH_TOOLTIP
	production.focus_mode = Control.FOCUS_NONE
	add_child(production)
	var pair := HBoxContainer.new()
	pair.add_theme_constant_override("separation", NEW_SEPARATION)
	add_child(pair)
	var knowledge := LookStyle.link(KNOWLEDGE_WORD, func() -> void: knowledge_pressed.emit())
	knowledge.name = "KnowledgeLink"
	knowledge.tooltip_text = HudKnowledgeVocab.LAUNCH_TOOLTIP
	knowledge.focus_mode = Control.FOCUS_NONE
	pair.add_child(knowledge)
	_new = LookStyle.text(LookStyle.NOTE_SIZE, LookStyle.Tone.GOLD, NEW_WORD)
	_new.name = "NewWord"
	_new.mouse_filter = Control.MOUSE_FILTER_STOP
	_new.visible = false
	pair.add_child(_new)


func set_new_count(count: int) -> void:
	_new_count = maxi(count, 0)
	_new.visible = _new_count > 0
	_new.tooltip_text = NEW_TIP_FORMAT % _new_count


func new_count() -> int:
	return _new_count
