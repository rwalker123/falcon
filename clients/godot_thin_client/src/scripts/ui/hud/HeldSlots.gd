class_name HeldSlots
extends RefCounted

## **A layout decided once per selection.** A row or a panel asks it for each width, height and choice;
## until `begin` is given another key a size only grows (or, asked for its least, only shrinks) and a
## choice stands, so a press changes words and pictures and never a place.

var _key: Variant = null
var _most: Dictionary = {}
var _least: Dictionary = {}
var _kept: Dictionary = {}


## Measure afresh where `key` is new. Answers whether it was.
func begin(key: Variant) -> bool:
	if typeof(key) == typeof(_key) and key == _key:
		return false
	_key = key.duplicate() if key is Array else key
	_most.clear()
	_least.clear()
	_kept.clear()
	return true


## The largest `wanted` asked for `id`.
func most(id: String, wanted: float) -> float:
	var held := maxf(float(_most.get(id, 0.0)), wanted)
	_most[id] = held
	return held


## What `id` was last held at, 0 for never.
func at(id: String) -> float:
	return float(_most.get(id, 0.0))


## The smallest `wanted` asked for `id`.
func least(id: String, wanted: float) -> float:
	var held := minf(float(_least.get(id, wanted)), wanted)
	_least[id] = held
	return held


func has(id: String) -> bool:
	return _kept.has(id)


## `value` the first time, and what was kept under `id` ever after.
func keep(id: String, value: Variant) -> Variant:
	if not _kept.has(id):
		_kept[id] = value
	return _kept[id]
