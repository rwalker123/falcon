extends Node

## The sounds of the place the player is looking at (autoload `EnvironmentSound`; no `class_name`, which
## would clash with that name): the ground, the people, the work and the animals of the selected hex, or the
## benches while the Production screen shows. It asks what is being looked at rather than being told, because
## that changes by a dozen routes (a click, a dock row, a new turn, fog). See `.claude/rules/client/environment-sound.md`.

const Table := preload("res://src/scripts/EnvironmentSoundTable.gd")
const RUN_SCENE_PATH := "res://src/Main.tscn"
const HEADLESS_DISPLAY := "headless"

const ASK_SECONDS := 0.1
## The subject key the Production screen's crafts ride under.
const CRAFTS := "crafts"
const SILENT := 0.0
## Seconds from silence to full, for a loop coming or going.
const BED_FADE_SECONDS := 1.5
## A call still sounding when the player looks elsewhere is let go faster than the land is.
const CALL_FADE_SECONDS := 0.5
const FIRST_CALL_SECONDS := 0.3
## No two calls sound quite alike, though the recordings are few.
const CALL_PITCH_SPREAD := 0.05

## What the land keeps behind the people, work or animals in front of it.
const LAND_BEHIND := 0.3
## What everything keeps on a hex nobody selected, only the middle of the view.
const UNCHOSEN := 0.6

## The whole map in view is nearly silent; from `ZOOM_FULL` in, everything is at full strength.
const ZOOM_FAR := 1.0
const ZOOM_FULL := 3.0
const ZOOM_FAR_GAIN := 0.08

var _map: Node = null
var _production: ProductionController = null
var _since_asked := ASK_SECONDS
## Loop name -> its player, made when first heard; and how loud each is, and is heading to be.
var _beds: Dictionary[String, AudioStreamPlayer] = {}
var _levels: Dictionary[String, float] = {}
var _targets: Dictionary[String, float] = {}

var _call: AudioStreamPlayer = null
var _call_level := SILENT
var _zoom_gain := SILENT
## The herd being listened to ("" for none), and what kind of animal it is.
var _herd_id := ""
var _species := ""
var _until_call := 0.0
var _last_take := 0


func _ready() -> void:
	# The pause menu's volume slider must be heard while it is dragged.
	process_mode = Node.PROCESS_MODE_ALWAYS
	_call = AudioStreamPlayer.new()
	add_child(_call)


## The run's map and its Production screen, asked from now on what the player is looking at.
func follow(map_view: Node, production: ProductionController) -> void:
	_map = map_view
	_production = production


func leave_run() -> void:
	_map = null
	_production = null


func _process(delta: float) -> void:
	_since_asked += delta
	if _since_asked >= ASK_SECONDS:
		_since_asked = 0.0
		_listen_to(_subject() if _can_hear() else {})
	var volume := ClientSettings.environment_volume * MusicPlayer.duck()
	_run_beds(delta, volume)
	_run_calls(delta, volume)


## The Production screen covers the map, so while it shows only the benches are heard.
func _subject() -> Dictionary:
	if _production != null and _production.is_showing():
		return {CRAFTS: _production.crafts_being_worked()}
	return _map.sound_subject()


## `subject` is `MapView.sound_subject`, or the crafts under `CRAFTS`; {} for silence.
func _listen_to(subject: Dictionary) -> void:
	_targets = targets_for(subject)
	# Off the map there is no zoom: a call still sounding fades from the level it had.
	if subject.has("zoom"):
		_zoom_gain = zoom_gain(float(subject["zoom"]))
	var herd_id := String(subject.get("herd_id", ""))
	if herd_id == _herd_id:
		return
	_herd_id = herd_id
	_species = String(subject.get("species", ""))
	_last_take = 0
	_until_call = FIRST_CALL_SECONDS


## How loud each loop should be for what the player is looking at.
static func targets_for(subject: Dictionary) -> Dictionary[String, float]:
	var targets: Dictionary[String, float] = {}
	if subject.is_empty():
		return targets
	if subject.has(CRAFTS):
		return _bench_targets(subject[CRAFTS])
	var near := zoom_gain(float(subject["zoom"]))
	if not bool(subject["chosen"]):
		near *= UNCHOSEN
	var people := bool(subject["people"])
	if people:
		var settled := Table.people_for(subject["stage"])
		targets[settled] = float(Table.BED_GAIN[settled]) * near
	var in_front := people or Table.CALLS.has(subject["species"])
	for material: String in subject["work"]:
		if Table.WORK_BY_MATERIAL.has(material):
			var bed: String = Table.WORK_BY_MATERIAL[material]
			targets[bed] = float(Table.BED_GAIN[bed]) * near
			in_front = true
	var land := Table.land_for(int(subject["terrain_id"]))
	if land != "":
		var share := LAND_BEHIND if in_front else 1.0
		targets[land] = float(Table.BED_GAIN[land]) * share * near
	return targets


## Each bench is softer the more crafts are going, so a busy camp is fuller but not louder.
static func _bench_targets(crafts: Array[String]) -> Dictionary[String, float]:
	var targets: Dictionary[String, float] = {}
	for craft in crafts:
		if Table.BENCH_BY_CRAFT.has(craft):
			var bed: String = Table.BENCH_BY_CRAFT[craft]
			targets[bed] = float(Table.BED_GAIN[bed]) / sqrt(crafts.size())
	return targets


static func zoom_gain(zoom: float) -> float:
	return clampf(remap(zoom, ZOOM_FAR, ZOOM_FULL, ZOOM_FAR_GAIN, 1.0), ZOOM_FAR_GAIN, 1.0)


func _run_beds(delta: float, volume: float) -> void:
	for bed in _targets:
		if not _beds.has(bed):
			_beds[bed] = _make_bed(bed)
			_levels[bed] = SILENT
	for bed in _beds:
		_levels[bed] = move_toward(_levels[bed], _targets.get(bed, SILENT), delta / BED_FADE_SECONDS)
		var player := _beds[bed]
		var heard := _levels[bed] > SILENT and volume > SILENT
		if heard:
			player.volume_db = linear_to_db(_levels[bed] * volume)
			if not player.playing:
				# Anywhere in the loop, so the same bird does not greet every visit.
				player.play(randf() * player.stream.get_length())
		elif player.playing:
			player.stop()


## Loaded by path on first use, never preloaded: see music.md on a fresh checkout's first import.
func _make_bed(bed: String) -> AudioStreamPlayer:
	var stream: AudioStreamMP3 = load(Table.bed_path(bed))
	stream.loop = true
	var player := AudioStreamPlayer.new()
	player.stream = stream
	add_child(player)
	return player


func _run_calls(delta: float, volume: float) -> void:
	if _call.playing:
		# A call from a herd no longer listened to: `_last_take` is 0 until the new one has called.
		if _last_take == 0:
			_call_level = move_toward(_call_level, SILENT, delta / CALL_FADE_SECONDS)
			if _call_level <= SILENT:
				_call.stop()
		_call.volume_db = linear_to_db(_call_level * _zoom_gain * volume)
		return
	if not Table.CALLS.has(_species):
		return
	_until_call -= delta
	if _until_call <= 0.0:
		_play_call(Table.CALLS[_species])
		_call.volume_db = linear_to_db(_call_level * _zoom_gain * volume)


func _play_call(row: Dictionary) -> void:
	var takes := int(row[Table.TAKES])
	# Never the same take twice running, when there is another.
	var take := randi_range(1, takes)
	if take == _last_take:
		take = take % takes + 1
	_last_take = take
	_call.stream = load(Table.call_path(_species, take))
	_call.pitch_scale = randf_range(1.0 - CALL_PITCH_SPREAD, 1.0 + CALL_PITCH_SPREAD)
	_call_level = float(row[Table.GAIN])
	_until_call = randf_range(row[Table.QUIET_MIN], row[Table.QUIET_MAX])
	_call.play()


## Only in the real game: every harness runs under a scene of its own.
func _can_hear() -> bool:
	if not is_instance_valid(_map) or DisplayServer.get_name() == HEADLESS_DISPLAY:
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == RUN_SCENE_PATH
