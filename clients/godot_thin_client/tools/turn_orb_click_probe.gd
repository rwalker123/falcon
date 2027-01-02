extends Node

## Dev-only verifier that **a real mouse click lands on the turn orb**: press and release events pushed
## through the viewport, not `pressed.emit()`. The face ends the turn once, a second click while the turn
## is in flight sends nothing, and the line and the arrows beside the orb take their own clicks.
## Prints PASS/FAIL, exits non-zero on failure.
##
##   godot --headless --path clients/godot_thin_client res://tools/turn_orb_click_probe.tscn

const TURN_ORB_SCENE := preload("res://src/ui/TurnOrb.tscn")
const Turn := preload("res://src/scripts/ui/hud/TurnController.gd")

var _hits := {"advance": 0, "line": 0, "step": 0}


func _ready() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var orb: TurnOrb = TURN_ORB_SCENE.instantiate()
	layer.add_child(orb)
	var turn := Turn.new(orb)
	turn.advance_requested.connect(func() -> void: _hits["advance"] += 1)
	orb.line_pressed.connect(func() -> void: _hits["line"] += 1)
	orb.stepped.connect(func(_direction: int) -> void: _hits["step"] += 1)
	await _frames(2)
	orb.show_need("A question at the fire", "A question", false, 0, 2)
	await _frames(2)
	await _click(orb.line_button())
	await _click(orb.find_child("NeedNext", true, false) as Control)
	await _click(orb.face_button())
	await _click(orb.face_button())
	print("turn_orb_click_probe: clicks landed ", _hits)
	if _hits == {"advance": 1, "line": 1, "step": 1}:
		print("turn_orb_click_probe: PASS")
		get_tree().quit(0)
	else:
		push_error("turn_orb_click_probe: FAIL")
		get_tree().quit(1)


func _click(target: Control) -> void:
	var at := target.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	get_viewport().push_input(motion, true)
	await _frames(1)
	for down: bool in [true, false]:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = down
		button.position = at
		button.global_position = at
		get_viewport().push_input(button, true)
		await _frames(1)


func _frames(n: int) -> void:
	for _i in range(n):
		await get_tree().process_frame
