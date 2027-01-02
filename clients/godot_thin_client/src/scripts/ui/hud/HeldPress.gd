class_name HeldPress
extends RefCounted

## **A choice shown before the server has answered it.** Every command is answered by one snapshot, and a
## snapshot replaces the list of the player's bands, so that list is how an answer is told. The choice
## stands until a snapshot agrees with it, or until as many have come as presses were sent: a refused
## press then goes back to what the server says. No nodes.

var _value: Variant = null
var _bands: Array = []
var _awaited := 0


## `value` was pressed while `bands` was the newest snapshot's list.
func hold(value: Variant, bands: Array) -> void:
	_value = value
	_bands = bands
	_awaited += 1


func forget() -> void:
	_value = null
	_awaited = 0


## What to show where the newest snapshot, whose list is `bands`, says `actual`.
func shown(actual: Variant, bands: Array) -> Variant:
	if _awaited == 0:
		return actual
	if not is_same(bands, _bands):
		_bands = bands
		_awaited -= 1
		if _awaited == 0 or actual == _value:
			forget()
			return actual
	return _value
