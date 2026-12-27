extends Node

## The music (autoload `MusicPlayer`; no `class_name`, which would clash with that name): which piece
## belongs to which moment. An autoload so a piece can fade across a scene swap instead of being cut off
## by it. See `.claude/rules/client/music.md`.

const Piece := preload("res://src/scripts/MusicPiece.gd")
const TITLE_PATH := "res://assets/music/title_theme.mp3"
const TITLE_GAP_SECONDS := 15.0
const WANDERING_PATH := "res://assets/music/wandering.mp3"
const WANDERING_GAP_SECONDS := 180.0
## Into a run before the first note: the title theme is still fading and the opening card is speaking.
const WANDERING_FIRST_DELAY_SECONDS := 8.0
## A settlement at one of these stages is still wandering (ids from `settlement_stage_config.json`).
const WANDERING_STAGES := ["nomadic", "camp"]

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
var _duck := DUCK_FULL
var _ducked := false
var _duck_tween: Tween = null


func _ready() -> void:
	# The pause menu must not stop the music, and its volume slider must still be heard.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_title = Piece.new(TITLE_PATH, TITLE_GAP_SECONDS)
	add_child(_title)
	_wandering = Piece.new(WANDERING_PATH, WANDERING_GAP_SECONDS)
	add_child(_wandering)
	ClientSettings.changed.connect(_apply_volume)
	_apply_volume()


func play_title() -> void:
	if _is_scene(TITLE_SCENE_PATH):
		_title.start()


func leave_title() -> void:
	_title.fade_out()


## The run's own rows of `populations` decide: people still wandering hear the wandering piece, and once
## they settle the playing under way ends in its own time and does not come back.
func update_run(populations: Array) -> void:
	if not _is_scene(RUN_SCENE_PATH):
		return
	if still_wandering(populations):
		_wandering.start(WANDERING_FIRST_DELAY_SECONDS)
	else:
		_wandering.finish()


func leave_run() -> void:
	_wandering.fade_out()
	set_narrator_speaking(false)


## True while the player has people and every settlement of theirs is at a wandering stage.
static func still_wandering(populations: Array) -> bool:
	var found := false
	for row in populations:
		if not (row is Dictionary and HudConst.is_player_unit(row)):
			continue
		var stage := String(HudFormat.settlement_stage_view(row)["id"])
		if stage == "":
			continue
		if not WANDERING_STAGES.has(stage):
			return false
		found = true
	return found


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
	for piece: Piece in [_title, _wandering]:
		piece.set_volume(ClientSettings.music_volume * _duck)


func _is_scene(path: String) -> bool:
	if DisplayServer.get_name() == HEADLESS_DISPLAY:
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == path
