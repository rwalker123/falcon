extends Node

## The music (autoload `MusicPlayer`; no `class_name`, which would clash with that name): which piece
## belongs to which moment. An autoload so a piece can fade across a scene swap instead of being cut off
## by it. See `.claude/rules/client/music.md`.

const Piece := preload("res://src/scripts/MusicPiece.gd")
const TITLE_PATH := "res://assets/music/title_theme.mp3"
const TITLE_GAP_SECONDS := 15.0
const WANDERING_PATH := "res://assets/music/wandering.mp3"
const SETTLED_PATH := "res://assets/music/settled.mp3"
const RUN_GAP_SECONDS := 180.0
## Into a run before the first note: the title theme is still fading and the opening card is speaking.
const RUN_FIRST_DELAY_SECONDS := 8.0
## The quiet between the end of one of a run's pieces and the start of the other.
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
var _duck := DUCK_FULL
var _ducked := false
var _duck_tween: Tween = null


func _ready() -> void:
	# The pause menu must not stop the music, and its volume slider must still be heard.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_title = Piece.new(TITLE_PATH, TITLE_GAP_SECONDS)
	add_child(_title)
	_wandering = Piece.new(WANDERING_PATH, RUN_GAP_SECONDS)
	add_child(_wandering)
	_settled = Piece.new(SETTLED_PATH, RUN_GAP_SECONDS)
	add_child(_settled)
	ClientSettings.changed.connect(_apply_volume)
	_apply_volume()


func play_title() -> void:
	if _is_scene(TITLE_SCENE_PATH):
		_title.start()


func leave_title() -> void:
	_title.fade_out()


## The player's own rows of `populations` decide which piece belongs to the run now. Called again with the
## same answer, it changes nothing.
func update_run(populations: Array) -> void:
	if not _is_scene(RUN_SCENE_PATH):
		return
	match life_of(populations):
		Life.WANDERING:
			_hand_over(_settled, _wandering)
		Life.SETTLED:
			_hand_over(_wandering, _settled)


## The old piece reaches its own end, a pause follows, and the new one begins.
func _hand_over(from: Piece, to: Piece) -> void:
	from.finish()
	var left := from.seconds_left()
	to.start(left + HANDOVER_PAUSE_SECONDS if left > 0.0 else RUN_FIRST_DELAY_SECONDS)


func leave_run() -> void:
	_wandering.fade_out()
	_settled.fade_out()
	set_narrator_speaking(false)


## One settlement past the wandering stages makes a settled people. UNKNOWN: no row of the player's
## carries a stage, which says nothing about how they live.
static func life_of(populations: Array) -> Life:
	var life := Life.UNKNOWN
	for row in populations:
		if not (row is Dictionary and HudConst.is_player_unit(row)):
			continue
		var stage := String(HudFormat.settlement_stage_view(row)["id"])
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


func _set_duck(level: float) -> void:
	_duck = level
	_apply_volume()


func _apply_volume() -> void:
	for piece: Piece in [_title, _wandering, _settled]:
		piece.set_volume(ClientSettings.music_volume * _duck)


func _is_scene(path: String) -> bool:
	if DisplayServer.get_name() == HEADLESS_DISPLAY:
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == path
