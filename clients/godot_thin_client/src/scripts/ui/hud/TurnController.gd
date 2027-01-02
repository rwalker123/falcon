extends RefCounted

## **What a press on the turn orb does**, and so the one word it wears. A question blocks the turn; each
## fight, a new danger and an unopened kit take one press first, in that order; otherwise it ends the turn.
## Half a second after the word or its meaning changes, presses are ignored, so a double press cannot end a
## turn. Alone at the table no state ignores presses for longer than `RESOLVE_TIMEOUT_SEC`.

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
const MSEC_PER_SEC := 1000.0
const NO_BAND := -1
const NEVER := -1

## `func() -> int` in msec; a harness holds time.
var now: Callable = Time.get_ticks_msec
## `func() -> bool`: other seats are played, so the turn waits on them and a second order is refused.
var others_seated: Callable = func() -> bool: return not ClientSettings.fog_off_allowed
## `func()`: send whatever is held back, called before the turn order goes.
var flush: Callable = Callable()

var _orb: TurnOrb = null
var _needs: Array[Need] = []
var _turn := 0
## The bands whose camps ending the turn would fight.
var _fights: Array[int] = []
## band id -> the turn its battle's card was shown.
var _fights_shown: Dictionary = {}
## Dangers the player has seen, by sighting. One is forgotten after a whole turn without it.
var _seen: Dictionary = {}
## The sightings any rows of this turn have named: a turn's rows arrive in parts.
var _present: Dictionary = {}
## A `Look` press is under way: the danger it draws covers every one of them.
var _covers_all := false
var _outfit_turn := NEVER
var _waiting := false
## The order did not leave, said until the next press or turn.
var _unsent := false
var _sent_at := 0
var _pause_began := 0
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
	_present = {}
	_covers_all = false
	_outfit_turn = NEVER
	_fights = []
	_fights_shown = {}
	_waiting = false
	_unsent = false
	_meaning = ""
	_paused_until = 0
	_orb.drop_resolving()
	_update()


func set_needs(needs: Array[Need]) -> void:
	_needs = needs
	_present.merge(_dangers())
	_update()


func set_turn(turn: int) -> void:
	if turn != _turn:
		var standing := _dangers()
		for sighting: String in _seen.keys():
			if not _present.has(sighting) and not standing.has(sighting):
				_seen.erase(sighting)
		_present = {}
		_covers_all = false
		_unsent = false
	_turn = turn
	_orb.set_turn(turn)
	_update()


## The bands whose camps ending the turn would fight.
func set_fights(band_ids: Array[int]) -> void:
	_fights = band_ids
	_update()


## The band whose battle the next `Fight` press shows, `NO_BAND` for none.
func fight_band() -> int:
	for band_id in _fights:
		if _fights_shown.get(band_id, NEVER) != _turn:
			return band_id
	return NO_BAND


## A need drawn in front of the player: a danger is new no longer, and a kit has been looked at.
func looked(need: Need) -> void:
	if need.danger:
		for other in _needs:
			if other == need or _covers_all:
				_see(other)
		_see(need)
		_covers_all = false
	if need.kind == HudAttentionVocab.ATTENTION_KIND_OPENING_LOADOUT:
		_outfit_turn = _turn
	_update()


## The turn order was refused or never left: back to `End turn` at once.
func refused() -> void:
	if not _waiting:
		return
	_unsent = true
	_free()


func unsent() -> bool:
	return _unsent


func word() -> String:
	return _word


func is_waiting() -> bool:
	return _waiting


## Waiting on other people, whose turn this client cannot hurry.
func waits_for_others() -> bool:
	return _waiting and bool(others_seated.call())


func press() -> void:
	var at := int(now.call())
	if _waiting or _orb.is_resolving() or at < _paused_until:
		if not _stuck(at):
			return
		var shown := _word
		_free()
		_paused_until = 0
		# The press means what the face said when it was made.
		if _word != shown:
			return
	_unsent = false
	match _word:
		V.WORD_ANSWER:
			need_requested.emit(_first(func(need: Need) -> bool: return need.group == V.Group.BLOCKING))
		V.WORD_FIGHT:
			var band_id := fight_band()
			_fights_shown[band_id] = _turn
			battle_card_requested.emit(band_id)
		V.WORD_LOOK:
			_covers_all = true
			need_requested.emit(_first(_is_new_danger))
		V.WORD_OUTFIT:
			need_requested.emit(_unlooked_kit())
		_:
			_advance()
	_update()


## Refusing for longer than the limit, which no state may do unless others are waited for.
func _stuck(at: int) -> bool:
	var limit := roundi(RESOLVE_TIMEOUT_SEC * MSEC_PER_SEC)
	if _waiting or _orb.is_resolving():
		return at - _sent_at >= limit and not (_waiting and bool(others_seated.call()))
	return at - _pause_began >= limit


func _free() -> void:
	_waiting = false
	_orb.drop_resolving()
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
	if flush.is_valid():
		flush.call()
	_waiting = true
	_waited = 0.0
	_sent_at = int(now.call())
	_orb.begin_resolving()
	_update()
	advance_requested.emit()


func _on_settled() -> void:
	_waiting = false
	_update()


func _is_new_danger(need: Need) -> bool:
	return need.danger and need.sightings().any(func(sighting: String) -> bool: return not _seen.has(sighting))


func _see(need: Need) -> void:
	if need.danger:
		for sighting: String in need.sightings():
			_seen[sighting] = true


func _dangers() -> Dictionary:
	var out: Dictionary = {}
	for need in _needs:
		if need.danger:
			for sighting: String in need.sightings():
				out[sighting] = true
	return out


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
	var fight := fight_band()
	var glow := TurnOrb.Glow.LIT
	if _waiting:
		_word = V.WORD_WAITING
		glow = TurnOrb.Glow.COLD
	elif blocking != null:
		_word = V.WORD_ANSWER
		meaning = blocking.key
	elif fight != NO_BAND:
		_word = V.WORD_FIGHT
		meaning = str(fight)
		glow = TurnOrb.Glow.DANGER
	elif danger != null:
		_word = V.WORD_LOOK
		meaning = danger.key
		glow = TurnOrb.Glow.DANGER
	elif kit != null:
		_word = V.WORD_OUTFIT
		meaning = kit.key
	else:
		_word = V.WORD_END
	var signature := V.KEY_FORMAT % [_word, meaning]
	if signature != _meaning:
		if _meaning != "":
			var at := int(now.call())
			if at >= _paused_until:
				_pause_began = at
			_paused_until = at + roundi(V.PRESS_PAUSE_SEC * MSEC_PER_SEC)
		_meaning = signature
	_orb.show_face(_word, glow)
	changed.emit()
