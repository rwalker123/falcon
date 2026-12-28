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
	_gap.timeout.connect(_on_gap_over)


## Begin after `delay` seconds, or carry on if the piece is already under way. A piece still waiting out
## its quiet waits the longer of the two. With a `delay`, a piece that is fading out finishes its fade and
## begins again after it; with none, it lifts straight back up and keeps its place. Asking again for a
## piece that is already waiting its turn changes nothing.
func start(delay: float = 0.0) -> void:
	if _player.playing and not (_fading_out and delay > 0.0):
		_repeats = true
		if _fading_out:
			_fading_out = false
			_fade_to(FADE_FULL, FADE_IN_SECONDS)
		return
	if _repeats:
		return
	_repeats = true
	var wait := maxf(delay, _gap.time_left)
	if wait > 0.0:
		_gap.start(wait)
	else:
		_play()


## Fade out and stop. Safe when nothing is playing, and a fade already under way keeps its pace.
func fade_out() -> void:
	_repeats = false
	_gap.stop()
	if _player.playing and not _fading_out:
		_fading_out = true
		_fade_to(FADE_SILENT, FADE_OUT_SECONDS)
		_fade_tween.tween_callback(_player.stop)


## Let the playing now under way reach its end, and do not play again. The quiet it is owed still runs.
func finish() -> void:
	_repeats = false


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


## The quiet is owed whether or not the piece is still wanted. Not mid-fade: the timer may already hold a
## queued start.
func _on_finished() -> void:
	if not _fading_out:
		_gap.start(_gap_seconds)


func _on_gap_over() -> void:
	if _repeats:
		_play()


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
