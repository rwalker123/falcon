extends BattleCard
class_name AttackPickerPanel

## **THE ATTACK PICKER** (`docs/plan_battles.md`, "Armies that meet on the way"): the small card an army-sighted
## row's `Attack` button opens. It lists the player's own units that can go (`ArmyTree.can_attack`: a Drafted
## unit at home or away but not fighting, and the Home guard, labelled "Send the home guard out"), one of them
## preselected -- the unit nearest the sighting -- and sends `unit_attack` when `Attack` is pressed. It renders
## the model it is handed; the pick is VIEW state held here, and the controller owns the command.

signal attack_confirmed(unit_id: int, enemy_unit: int)

const PAYLOAD_ENEMY := "enemy"
const PAYLOAD_HEADING := "heading"
const PAYLOAD_CANDIDATES := "candidates"
const PAYLOAD_PRESELECTED := "preselected"

var _enemy: int = 0
var _selected: int = HudArmyVocab.NO_UNIT
var _payload: Dictionary = {}

func _ready() -> void:
	configure("AttackPickerPanel", HudArmyVocab.ATTACK_TITLE, HudArmyVocab.ATTACK_WIDTH,
		HudArmyVocab.ATTACK_PLACEMENT_X)

func selected_unit() -> int:
	return _selected

func select_unit(unit_id: int) -> void:
	_selected = unit_id
	render(_payload)

## `payload`: `enemy` (the sighted army's unit id), `heading`, `candidates` (unit dicts) and `preselected`
## (the unit id to start on, honoured only on a NEW enemy so a snapshot re-render keeps the player's pick).
func render(payload: Dictionary) -> void:
	var enemy := int(payload.get(PAYLOAD_ENEMY, 0))
	var candidates: Array = payload.get(PAYLOAD_CANDIDATES, [])
	if enemy != _enemy:
		_enemy = enemy
		_selected = int(payload.get(PAYLOAD_PRESELECTED, HudArmyVocab.NO_UNIT))
	_payload = payload
	var ids: Array = candidates.map(func(u: Dictionary) -> int: return int(u.get(HudArmyVocab.UNIT_ID_KEY, 0)))
	if not ids.has(_selected) and not ids.is_empty():
		_selected = int(ids[0])
	var body := fresh_body()
	var heading := HudWidgets.alloc_hint_label(String(payload.get(PAYLOAD_HEADING, "")))
	heading.name = "AttackHeading"
	heading.add_theme_color_override("font_color", HudStyle.INK)
	body.add_child(heading)
	if candidates.is_empty():
		var none := HudWidgets.alloc_hint_label(HudArmyVocab.ATTACK_NONE)
		none.name = "AttackNone"
		none.add_theme_color_override("font_color", HudStyle.WARN)
		body.add_child(none)
	for unit_variant in candidates:
		var unit: Dictionary = unit_variant
		var id := int(unit.get(HudArmyVocab.UNIT_ID_KEY, 0))
		var button := Button.new()
		button.name = "Pick_%d" % id
		button.text = _unit_label(unit)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = Control.FOCUS_NONE
		HudStyle.apply_button(button, "primary" if id == _selected else "ghost")
		button.pressed.connect(func() -> void: select_unit(id))
		body.add_child(button)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	var confirm := Button.new()
	confirm.name = "AttackConfirm"
	confirm.text = HudArmyVocab.ATTACK_CONFIRM
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.disabled = candidates.is_empty()
	HudStyle.apply_button(confirm, "armed")
	confirm.pressed.connect(func() -> void: attack_confirmed.emit(_selected, _enemy))
	row.add_child(confirm)
	var cancel := Button.new()
	cancel.name = "AttackCancel"
	cancel.text = HudArmyVocab.ATTACK_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(func() -> void: closed.emit())
	row.add_child(cancel)
	body.add_child(row)
	present()

func _unit_label(unit: Dictionary) -> String:
	if String(unit.get(HudArmyVocab.UNIT_KIND_KEY, "")) == HudArmyVocab.KIND_HOME:
		return HudArmyVocab.ATTACK_HOME_GUARD
	return HudArmyVocab.ATTACK_UNIT_FORMAT % [String(unit.get(HudArmyVocab.UNIT_NAME_KEY, "")),
		int(unit.get(HudArmyVocab.UNIT_WARRIORS_KEY, 0))]
