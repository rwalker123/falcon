extends Node

## The music (autoload `MusicPlayer`; no `class_name`, which would clash with that name). An autoload so
## a piece outlives the scene that asked for it: the title theme fades out over the start of a run
## instead of being cut off by the scene swap. See `.claude/rules/client/music.md`.

## A path and not a `preload`: an autoload is parsed during a fresh checkout's first import, before the
## mp3 has been imported, and a preload there fails the whole script. It is loaded on first play.
const TITLE_THEME_PATH := "res://assets/music/title_theme.mp3"
## The one scene the title theme belongs to. Every harness runs under a scene of its own, so none of
## them can start it.
const TITLE_SCENE_PATH := "res://src/ui/LandingScreen.tscn"
const PLAYER_NODE_NAME := "TitleTheme"
const HEADLESS_DISPLAY := "headless"
## The quiet between one playing of the title theme and the next.
const TITLE_REPEAT_GAP_SECONDS := 15.0
const FADE_OUT_SECONDS := 3.0
## Coming back to the menu mid-fade (the Options pane's theme "Apply now") lifts it back up.
const FADE_IN_SECONDS := 1.0
const FADE_FULL := 1.0
const FADE_SILENT := 0.0

var _player: AudioStreamPlayer = null
var _gap: Timer = null
var _fade_tween: Tween = null
## Multiplies the player's volume setting; 0 while nothing is meant to be heard.
var _fade := FADE_SILENT


func _ready() -> void:
	# The pause menu's volume slider must keep working on a paused tree.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_player = AudioStreamPlayer.new()
	_player.name = PLAYER_NODE_NAME
	add_child(_player)
	_gap = Timer.new()
	_gap.one_shot = true
	_gap.wait_time = TITLE_REPEAT_GAP_SECONDS
	add_child(_gap)
	_player.finished.connect(_gap.start)
	_gap.timeout.connect(_player.play)
	ClientSettings.changed.connect(_apply_volume)


## Start the title theme, or lift it back up if it is still fading from a moment ago.
func play_title() -> void:
	if not _on_title_screen():
		return
	if _player.playing or not _gap.is_stopped():
		_fade_to(FADE_FULL, FADE_IN_SECONDS)
		return
	if _player.stream == null:
		_player.stream = load(TITLE_THEME_PATH)
	_kill_fade()
	_set_fade(FADE_FULL)
	_player.play()


## Fade the title theme out and stop it. Safe to call when nothing is playing.
func leave_title() -> void:
	_fade_to(FADE_SILENT, FADE_OUT_SECONDS)
	_fade_tween.tween_callback(_stop)


func _stop() -> void:
	_gap.stop()
	_player.stop()


func _on_title_screen() -> bool:
	if DisplayServer.get_name() == HEADLESS_DISPLAY:
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == TITLE_SCENE_PATH


func _fade_to(level: float, seconds: float) -> void:
	_kill_fade()
	_fade_tween = create_tween()
	_fade_tween.tween_method(_set_fade, _fade, level, seconds)


func _kill_fade() -> void:
	if _fade_tween != null:
		_fade_tween.kill()
		_fade_tween = null


func _set_fade(level: float) -> void:
	_fade = level
	_apply_volume()


func _apply_volume() -> void:
	_player.volume_db = linear_to_db(ClientSettings.music_volume * _fade)
