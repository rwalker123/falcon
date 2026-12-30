extends Node

## The music (autoload `MusicPlayer`; no `class_name`, which would clash with that name): which piece
## belongs to which moment. An autoload so a piece can fade across a scene swap instead of being cut off
## by it. See `.claude/rules/client/music.md`.

const Piece := preload("res://src/scripts/MusicPiece.gd")
const TITLE_PATH := "res://assets/music/title_theme.mp3"
const TITLE_GAP_SECONDS := 15.0
const WANDERING_PATH := "res://assets/music/wandering.mp3"
const SETTLED_PATH := "res://assets/music/settled.mp3"
const HARDSHIP_PATH := "res://assets/music/hardship.mp3"
const RUN_GAP_SECONDS := 180.0
const BATTLE_PATH := "res://assets/music/battle.mp3"
const BATTLE_GAP_SECONDS := 6.0
## Into a run before the first note: the title theme is still fading and the opening lines are being read.
const RUN_FIRST_DELAY_SECONDS := 8.0
## The quiet between the end of one of a run's pieces, or of a battle, and the start of the next.
const HANDOVER_PAUSE_SECONDS := 20.0
## A settlement at one of these stages is still wandering (ids from `settlement_stage_config.json`).
const WANDERING_STAGES := ["nomadic", "camp"]
enum Life { UNKNOWN, WANDERING, SETTLED }

## A piece plays only under its own scene. Every harness runs under a scene of its own, so none of them
## can start one.
const TITLE_SCENE_PATH := "res://src/ui/LandingScreen.tscn"
const RUN_SCENE_PATH := "res://src/Main.tscn"
const HEADLESS_DISPLAY := "headless"

## What is left of the music while the narrator reads, and how fast it dips and returns.
const DUCK_FULL := 1.0
const DUCK_SPEAKING := 0.3
const DUCK_DOWN_SECONDS := 0.5
const DUCK_UP_SECONDS := 2.0

var _title: Piece = null
var _wandering: Piece = null
var _settled: Piece = null
var _hardship: Piece = null
var _battle: Piece = null
var _duck := DUCK_FULL
var _ducked := false
var _duck_tween: Tween = null


func _ready() -> void:
	# The pause menu must not stop the music, and its volume slider must still be heard.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_title = _add_piece(TITLE_PATH, TITLE_GAP_SECONDS)
	_wandering = _add_piece(WANDERING_PATH, RUN_GAP_SECONDS)
	_settled = _add_piece(SETTLED_PATH, RUN_GAP_SECONDS)
	_hardship = _add_piece(HARDSHIP_PATH, RUN_GAP_SECONDS)
	_battle = _add_piece(BATTLE_PATH, BATTLE_GAP_SECONDS)
	ClientSettings.changed.connect(_apply_volume)
	_apply_volume()


func _add_piece(path: String, gap_seconds: float) -> Piece:
	var piece := Piece.new(path, gap_seconds)
	add_child(piece)
	return piece


func play_title() -> void:
	if _is_scene(TITLE_SCENE_PATH):
		_title.start()


func leave_title() -> void:
	_title.fade_out()


## Which piece belongs to the run now, from the player's bands, whether any of them is starving and whether
## their people fight this turn. Asked every frame of the stream; with the same answer it changes nothing.
func update_run(bands: Array, starving: bool, fighting: bool) -> void:
	if not _is_scene(RUN_SCENE_PATH):
		return
	if fighting:
		for piece in _calm_pieces():
			piece.fade_out()
		_battle.start()
		return
	var after_battle := _battle.is_wanted()
	_battle.fade_out()
	var piece := _hardship if starving else _piece_of(life_of(bands))
	if piece != null:
		_hand_over_to(piece, after_battle)


## Whatever else is playing reaches its own end, a pause follows, and `piece` begins. With nothing playing,
## the pause alone, except before the first piece of a run.
func _hand_over_to(piece: Piece, after_battle: bool) -> void:
	var run_under_way := after_battle
	var left := 0.0
	for other in _calm_pieces():
		run_under_way = run_under_way or other.is_wanted()
		if other != piece:
			other.finish()
			left = maxf(left, other.seconds_left())
	var delay_if_quiet := HANDOVER_PAUSE_SECONDS if run_under_way else RUN_FIRST_DELAY_SECONDS
	piece.start(left + HANDOVER_PAUSE_SECONDS if left > 0.0 else delay_if_quiet)


func _calm_pieces() -> Array[Piece]:
	return [_wandering, _settled, _hardship]


func _piece_of(life: Life) -> Piece:
	match life:
		Life.WANDERING:
			return _wandering
		Life.SETTLED:
			return _settled
	return null


func leave_run() -> void:
	for piece in _calm_pieces():
		piece.fade_out()
	_battle.fade_out()
	set_narrator_speaking(false)


## One settlement past the wandering stages makes a settled people. UNKNOWN: no band carries
## a stage, which says nothing about how they live.
static func life_of(bands: Array) -> Life:
	var life := Life.UNKNOWN
	for band: Dictionary in bands:
		var stage := String(HudFormat.settlement_stage_view(band)["id"])
		if stage == "":
			continue
		if not WANDERING_STAGES.has(stage):
			return Life.SETTLED
		life = Life.WANDERING
	return life


## Asked every frame by the HUD; a no-op unless the answer changed.
func set_narrator_speaking(speaking: bool) -> void:
	if speaking == _ducked:
		return
	_ducked = speaking
	if _duck_tween != null:
		_duck_tween.kill()
	_duck_tween = create_tween()
	_duck_tween.tween_method(_set_duck, _duck,
		DUCK_SPEAKING if speaking else DUCK_FULL,
		DUCK_DOWN_SECONDS if speaking else DUCK_UP_SECONDS)


## What the narrator leaves of every other sound, 1 while nobody reads.
func duck() -> float:
	return _duck


func _set_duck(level: float) -> void:
	_duck = level
	_apply_volume()


func _apply_volume() -> void:
	var volume := ClientSettings.music_volume * _duck
	for piece: Piece in [_title, _battle] + _calm_pieces():
		piece.set_volume(volume)


func _is_scene(path: String) -> bool:
	if DisplayServer.get_name() == HEADLESS_DISPLAY:
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == path
