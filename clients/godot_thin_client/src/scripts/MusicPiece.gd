extends Node

## One piece of music and when it sounds: it plays, leaves its gap of quiet, and plays again until told
## to stop. `MusicPlayer` owns one per piece and says when. See `.claude/rules/client/music.md`.

const FADE_FULL := 1.0
const FADE_SILENT := 0.0
const FADE_OUT_SECONDS := 3.0
## Asked for again while still fading out (the Options pane's theme "Apply now"): lifted back up.
const FADE_IN_SECONDS := 1.0

## A path and not a `preload`: the player is an autoload, parsed during a fresh checkout's first import,
## before any mp3 has been imported, and a preload there fails the whole script. Loaded on first play.
var _path := ""
var _gap_seconds := 0.0
var _player: AudioStreamPlayer = null
var _gap: Timer = null
var _fade_tween: Tween = null
var _repeats := false
var _fading_out := false
var _fade := FADE_SILENT
## The volume setting and the narrator's dip, as one linear factor.
var _volume := FADE_FULL


func _init(path: String, gap_seconds: float) -> void:
	_path = path
	_gap_seconds = gap_seconds


func _ready() -> void:
	_player = AudioStreamPlayer.new()
	add_child(_player)
	_gap = Timer.new()
	_gap.one_shot = true
	add_child(_gap)
	_player.finished.connect(_on_finished)
	_gap.timeout.connect(_play)


## Begin after `delay` seconds, or carry on if the piece is already under way.
func start(delay: float = 0.0) -> void:
	_repeats = true
	_fading_out = false
	if _player.playing:
		_fade_to(FADE_FULL, FADE_IN_SECONDS)
	elif not _gap.is_stopped():
		_set_fade(FADE_FULL)
	elif delay > 0.0:
		_gap.start(delay)
	else:
		_play()


## Fade out and stop. Safe when nothing is playing.
func fade_out() -> void:
	_repeats = false
	_gap.stop()
	if _player.playing:
		_fading_out = true
		_fade_to(FADE_SILENT, FADE_OUT_SECONDS)
		_fade_tween.tween_callback(_player.stop)


## Let the playing now under way reach its end, and do not play again.
func finish() -> void:
	_repeats = false
	_gap.stop()


## Started, and not told to stop since.
func is_wanted() -> bool:
	return _repeats


## How long the playing now under way still has to run; 0 when nothing is playing, or it is only fading out.
func seconds_left() -> float:
	if _fading_out or not _player.playing:
		return 0.0
	return _player.stream.get_length() - _player.get_playback_position()


func set_volume(linear: float) -> void:
	_volume = linear
	_apply_volume()


func _play() -> void:
	if _player.stream == null:
		_player.stream = load(_path)
	_fading_out = false
	_kill_fade()
	_set_fade(FADE_FULL)
	_player.play()


func _on_finished() -> void:
	if _repeats:
		_gap.start(_gap_seconds)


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
	_player.volume_db = linear_to_db(_volume * _fade)
