extends RefCounted

## **What a press on the turn orb does**, and so the one word it wears. A question blocks the turn; a fight,
## an unopened kit and a new danger each take one press first; otherwise it ends the turn. Half a second
## after the word or its meaning changes, presses are ignored, so a double press cannot end a turn.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")

signal advance_requested
## Open this need: the question, the kit, or the new danger.
signal need_requested(need: Need)
## Show the card of the battle ending the turn would start.
signal battle_card_requested(band_id: int)
## The word, its meaning or the wait changed.
signal changed

## Seconds a turn may stay unanswered before the orb takes presses again.
const RESOLVE_TIMEOUT_SEC := 8.0
const NO_BAND := -1
const NEVER := -1

## `func() -> int` in msec; a harness holds time.
var now: Callable = Time.get_ticks_msec
## `func() -> bool`: other seats are played, so the turn waits on them and a second order is refused.
var others_seated: Callable = func() -> bool: return not ClientSettings.fog_off_allowed

var _orb: TurnOrb = null
var _needs: Array[Need] = []
var _turn := 0
var _fight_band := NO_BAND
## Dangers the player has looked at, by key, while they last.
var _seen: Dictionary = {}
var _outfit_turn := NEVER
var _fight_turn := NEVER
var _waiting := false
var _waited := 0.0
var _word := V.WORD_END
var _meaning := ""
var _paused_until := 0


func _init(orb: TurnOrb) -> void:
	_orb = orb
	_orb.pressed.connect(press)
	_orb.settled.connect(_on_settled)
	_orb.waited.connect(wait)
	_update()


## A new world: nothing seen, looked at or waited for carries over.
func reset() -> void:
	_needs = []
	_seen = {}
	_outfit_turn = NEVER
	_fight_turn = NEVER
	_fight_band = NO_BAND
	_waiting = false
	_meaning = ""
	_paused_until = 0
	_update()


func set_needs(needs: Array[Need]) -> void:
	_needs = needs
	var present: Dictionary = {}
	for need in needs:
		if need.danger:
			present[need.key] = true
	for key: String in _seen.keys():
		if not present.has(key):
			_seen.erase(key)
	_update()


func set_turn(turn: int) -> void:
	_turn = turn
	_orb.set_turn(turn)
	_update()


## The band whose camp ending the turn would fight, `NO_BAND` for none.
func set_fight(band_id: int) -> void:
	_fight_band = band_id
	_update()


## A need the player has been shown: a danger is new no longer, and a kit has been looked at.
func looked(need: Need) -> void:
	if need.danger:
		_seen[need.key] = true
	if need.kind == HudAttentionVocab.ATTENTION_KIND_OPENING_LOADOUT:
		_outfit_turn = _turn
	_update()


func word() -> String:
	return _word


func is_waiting() -> bool:
	return _waiting


## Waiting on other people, whose turn this client cannot hurry.
func waits_for_others() -> bool:
	return _waiting and bool(others_seated.call())


func press() -> void:
	if _waiting or _orb.is_resolving() or int(now.call()) < _paused_until:
		return
	match _word:
		V.WORD_ANSWER:
			need_requested.emit(_first(func(need: Need) -> bool: return need.group == V.Group.BLOCKING))
		V.WORD_FIGHT:
			if _fight_turn == _turn:
				_advance()
			else:
				_fight_turn = _turn
				battle_card_requested.emit(_fight_band)
		V.WORD_OUTFIT:
			var kit := _unlooked_kit()
			looked(kit)
			need_requested.emit(kit)
		V.WORD_LOOK:
			var first := _first(_is_new_danger)
			# One press shows the first and covers them all: the next ends the turn.
			for need in _needs:
				if need.danger:
					_seen[need.key] = true
			need_requested.emit(first)
		_:
			_advance()
	_update()


## Time passing on a turn in flight. Alone at the table, a turn never answered frees the orb.
func wait(delta: float) -> void:
	if not _waiting or bool(others_seated.call()):
		return
	_waited += delta
	if _waited >= RESOLVE_TIMEOUT_SEC:
		_waiting = false
		_orb.give_up_resolving()
		_update()


func _advance() -> void:
	_waiting = true
	_waited = 0.0
	_orb.begin_resolving()
	_update()
	advance_requested.emit()


func _on_settled() -> void:
	_waiting = false
	_update()


func _is_new_danger(need: Need) -> bool:
	return need.danger and not _seen.has(need.key)


func _unlooked_kit() -> Need:
	if _outfit_turn == _turn:
		return null
	return _first(func(need: Need) -> bool: return need.kind == HudAttentionVocab.ATTENTION_KIND_OPENING_LOADOUT)


func _first(fits: Callable) -> Need:
	for need in _needs:
		if need.group != V.Group.ANSWERED and fits.call(need):
			return need
	return null


func _update() -> void:
	# The turn that was sent has come: the wait is over, whatever the number is still doing.
	var meaning := ""
	var blocking := _first(func(need: Need) -> bool: return need.group == V.Group.BLOCKING)
	var kit := _unlooked_kit()
	var danger := _first(_is_new_danger)
	var glow := TurnOrb.Glow.LIT
	if _waiting:
		_word = V.WORD_WAITING
		glow = TurnOrb.Glow.COLD
	elif blocking != null:
		_word = V.WORD_ANSWER
		meaning = blocking.key
	elif _fight_band != NO_BAND:
		_word = V.WORD_FIGHT
		meaning = "end" if _fight_turn == _turn else str(_fight_band)
		glow = TurnOrb.Glow.DANGER
	elif kit != null:
		_word = V.WORD_OUTFIT
		meaning = kit.key
	elif danger != null:
		_word = V.WORD_LOOK
		meaning = danger.key
		glow = TurnOrb.Glow.DANGER
	else:
		_word = V.WORD_END
	var signature := V.KEY_FORMAT % [_word, meaning]
	if signature != _meaning:
		if _meaning != "":
			_paused_until = int(now.call()) + roundi(V.PRESS_PAUSE_SEC * 1000.0)
		_meaning = signature
	_orb.show_face(_word, glow)
	changed.emit()
