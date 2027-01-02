class_name FocusShown

## **Whether focus handed over by the code is drawn**: after a press of the mouse it is held but not
## drawn; after a key or a pad it is. The views report what they are pressed with (`note`) and take the
## focus through `grab`. A mouse press on a control itself is the engine's to hide.

static var by_pointer := false


static func note(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		by_pointer = true
	elif event is InputEventKey or event is InputEventJoypadButton:
		by_pointer = false


static func grab(control: Control) -> void:
	control.grab_focus(by_pointer)
