extends BattleCard
class_name BattlePanel

## **THE ONE BATTLE PANEL** (`docs/plan_battles.md`, `.claude/rules/client/hud-modules.md` -> "One battle panel"): the
## whole of one fight in one stage question, **ITS FULL SIZE FROM THE FIRST FRAME** -- every section below is built, and its
## height reserved, before the replay starts, so nothing is added under it later and nothing re-centres mid-replay.
## TOP TO BOTTOM: the title row; the FIELD BOX (each side's name and mix, the standing count with this round's losses flashing
## beside it, one split bar -- standing, wounded, dead -- and the dead and wounded in words; ROUND in the middle; the verdict
## fading in as an overlay ON the box at the end); the round's log line; the TRANSPORT (restart, play/pause, skip, a timeline
## marked by round, 1x 2x 4x Max); a reserved morale slot; and, only while the fight is unsettled, one row per army / militia / pack group that started with someone, with its
## order buttons. A unit group has no row: one `OobLink` opens the order of battle, where its orders are.
##
## **THE COUNTS ARE `HudCampStoryVocab`'s, ONE SET.** The replay is a pure function of TIME (`HudCampStoryVocab.replay_at`): at
## every round boundary and at the end each side's dead and wounded are the prior tally plus the rounds' deltas
## (`replay_frames`) -- exactly `losses()`, so the field box, the round log and the feed never disagree.
## **A SETTLED BATTLE HAS NO CONTROLS, and nothing opens behind it:** its rows are not built. The controller holds the
## last state because the server sends the result for one frame only.
##
## **A ROW IS GRAPHICS, NOT WORDS.** Who (Army / Militia / the pack), where (Front), a strength bar split standing /
## wounded / dead with a tick where the group breaks, a broken mark and a pursue mark (both icons with hover tooltips),
## and the group's one order for the next turn. Counts live in the bar's tooltip; stances and weapons live behind the
## side's TOE link, never as rows here. No raw engine figure is ever drawn: every number is a whole person.
##
## **THE REPLAY KEEPS ITS PLACE ACROSS RE-RENDERS** (`_anim_key`): a re-render of the same battle state (a new army list, an
## order press) resumes where the replay was and never replays; only a payload that says `replay` for a NEW key starts one.
## **A NARROW ROOM RE-FORMS THE FIELD BOX** (`HudCampStoryVocab.FIELD_NARROW_BELOW_ROOM`, chosen by the room's width and
## never by content): name over mix, "of N", the words wrapping into two reserved lines, tighter metrics and shorter group
## rows. The replay's clock, play state and verdict carry across the change.
## **THE SPEED IS THE PLAYER'S AND IS KEPT** (`ClientSettings.battle_replay_speed`): Max has no limit, one ROUND per frame.

signal order_requested(group: String, order: String)
signal pursue_requested(group: String, on: bool)
signal front_requested(group: String, front: String)
## The empty militia row's link: open this camp's band, where the militia is set.
signal militia_setting_requested(band_id: int)
## The OobLink was pressed: open the order of battle on the viewer's first unit in this fight, where unit orders live.
signal order_of_battle_requested(unit_id: int)
## One of the four victory orders was pressed for the viewer's unit awaiting it at this camp.
signal victory_requested(unit_id: int, order: String)

const PAYLOAD_BATTLE := "battle"
## The viewer's side of the battle, resolved by the controller: the camp's name, whether the camp is the
## viewer's own, and the viewer's own units (`{unit id: name}`) so a unit group is told mine from theirs.
const PAYLOAD_CAMP_NAME := "camp_name"
const PAYLOAD_CAMP_MINE := "camp_mine"
const PAYLOAD_MY_UNITS := "my_units"
## The Home guard's militia setting word ("none" / "half" / "all") and the camp's band id, for the verdict's WHY
## line and the empty militia row's link.
const PAYLOAD_MILITIA := "militia"
const PAYLOAD_CAMP_ID := "camp_id"
## The unit the `OobLink` opens the order of battle on (`NO_UNIT` for none, which draws no link): resolved by the controller.
const PAYLOAD_OOB_UNIT := "oob_unit"
## Whether this state of the battle has not been replayed yet, the key naming the state (`<id>:<rounds>`) and the camp's
## morale `{before, after}` when it moved.
const PAYLOAD_REPLAY := "replay"
const PAYLOAD_REPLAY_KEY := "replay_key"
## An ONLOOKER's battle (neither side the viewer's): the panel has no controls, and each side is named by its people.
## `PAYLOAD_CAMP_MINE` then says whether the battle is at a camp (the camp's side is the "you" slot of the one count) and
## `PAYLOAD_MY_UNITS` holds the unit ids of that slot's side.
const PAYLOAD_ONLOOKER := "onlooker"
const PAYLOAD_PEOPLE_CAMP := "people_camp"
const PAYLOAD_PEOPLE_ATTACKER := "people_attacker"
const PAYLOAD_MORALE := "morale"
## The viewer's OWN `army.occupations` row at this battle's camp (`{}` when none) and the current turn: while the row is
## there the panel carries the four victory orders under the verdict, with the default and its countdown.
const PAYLOAD_VICTORY := "victory"
const PAYLOAD_TURN := "turn"
const MORALE_BEFORE_KEY := "before"
const MORALE_AFTER_KEY := "after"

## The two sides of the field box, and the node names the harnesses read them by.
const SIDE_YOU := "you"
const SIDE_THEM := "them"
const NODE_YOU := "You"
const NODE_THEM := "Them"

var _payload: Dictionary = {}
var _camp_mine := true
var _onlooker := false
var _people_camp := ""
var _people_attacker := ""
var _my_units: Dictionary = {}
var _attacker_name := ""
## The battle as last rendered: the replay log and the cost line read the pack's animals from it.
var _battle: Dictionary = {}
var _attacker_unit := 0
var _field := false
var _camp_name := ""
var _militia := 0
var _camp_id := 0
var _oob_unit := HudArmyVocab.NO_UNIT
var _frames: Array = []
## The tally before the first round: always zero, since the sim's round log covers the whole battle.
var _before: Dictionary = {}
## The middle column's caption, retitled by `_apply_time` once the fight spans more than one turn.
var _round_caption: Label = null
var _anim_key := ""
## The replay's clock: seconds into it, whether it is running, and how opaque the verdict overlay has faded in.
var _t := 0.0
var _total := 0.0
var _playing := false
var _verdict_alpha := 0.0
## Whether the body on screen was built in the narrow form.
var _narrow := false
var _field_box: Control = null
var _sides: Dictionary = {}
var _round_number: Label = null
var _round_of: Label = null
var _overlay: Control = null
var _log_label: Label = null
var _slider: HSlider = null
var _marks: RoundMarks = null
var _play_button: Button = null
var _play_glyph: TransportGlyph = null
var _speed_buttons: Dictionary = {}
var _morale_label: Label = null
var _tag_nodes: Array = []

func _ready() -> void:
	configure("BattlePanel", HudBattleVocab.BATTLE_TITLE, HudBattleVocab.BATTLE_WIDTH,
		HudBattleVocab.BATTLE_PLACEMENT_X)
	set_process(false)

func _process(delta: float) -> void:
	# A replay waiting behind another question (hidden in the stage) does not play out unseen.
	if _playing and is_visible_in_tree():
		_advance(delta)
	var target := 1.0 if is_replay_done() else 0.0
	if not is_equal_approx(_verdict_alpha, target):
		_verdict_alpha = move_toward(_verdict_alpha, target, delta / HudCampStoryVocab.REPLAY_VERDICT_FADE_SECONDS)
		_overlay.modulate.a = _verdict_alpha
	set_process(_playing or not is_equal_approx(_verdict_alpha, target))

## Move the clock on: `delta` seconds at the chosen speed, or -- at Max, which has no limit -- to the START OF THE NEXT ROUND, so
## a fight of N rounds is N frames and a one-round fight shows only its result.
func _advance(delta: float) -> void:
	var speed: int = ClientSettings.battle_replay_speed
	if speed == HudCampStoryVocab.REPLAY_SPEED_MAX:
		var index := int(floor(_t / HudCampStoryVocab.REPLAY_ROUND_SECONDS + HudCampStoryVocab.REPLAY_BOUNDARY_EPSILON))
		_t = minf(_total, float(index + 1) * HudCampStoryVocab.REPLAY_ROUND_SECONDS)
	else:
		_t = minf(_total, _t + delta * float(speed))
	if _t >= _total:
		_playing = false
	_apply_time()

func is_replay_done() -> bool:
	return _t >= _total

func is_playing() -> bool:
	return _playing

## The replay's clock and length, in seconds (`REPLAY_ROUND_SECONDS` a round).
func replay_time() -> float:
	return _t

func replay_total() -> float:
	return _total

## The round the clock is in (0-based); the last once the replay is done.
func replay_frame_index() -> int:
	return int(HudCampStoryVocab.replay_at(_frames, _before, _t)["round_index"]) if not _frames.is_empty() else 0

func replay_frames() -> Array:
	return _frames

## Where the LATEST turn's first round begins on the clock (seconds): a new turn plays only its own rounds, and a restart
## goes back here. The whole timeline still spans `0..replay_total()`.
func latest_turn_start() -> float:
	if _frames.is_empty():
		return 0.0
	var latest := int((_frames[_frames.size() - 1] as Dictionary)["turn"])
	for index in range(_frames.size()):
		if int((_frames[index] as Dictionary)["turn"]) == latest:
			return float(index) * HudCampStoryVocab.REPLAY_ROUND_SECONDS
	return 0.0

## Whether the fight spans more than one turn (the middle column and the timeline then name turns).
func is_multi_turn() -> bool:
	return not _frames.is_empty() and int((_frames[_frames.size() - 1] as Dictionary)["turn"]) > 1

func is_narrow() -> bool:
	return _narrow

func _room_is_narrow() -> bool:
	return _bounds_rect().size.x < HudCampStoryVocab.FIELD_NARROW_BELOW_ROOM

## A room that crossed the narrow threshold rebuilds the body first, keeping the replay where it was.
func refit() -> void:
	if not _payload.is_empty() and _room_is_narrow() != _narrow:
		var at := _t
		var playing := _playing
		var alpha := _verdict_alpha
		render(_payload)
		_t = at
		_playing = playing
		_verdict_alpha = alpha
		_overlay.modulate.a = alpha
		_apply_time()
		set_process(_playing or not is_equal_approx(alpha, 1.0 if is_replay_done() else 0.0))
	super.refit()

func render(payload: Dictionary) -> void:
	_payload = payload
	_narrow = _room_is_narrow()
	var battle: Dictionary = payload.get(PAYLOAD_BATTLE, {})
	_camp_mine = bool(payload.get(PAYLOAD_CAMP_MINE, true))
	_my_units = payload.get(PAYLOAD_MY_UNITS, {})
	_militia = int(payload.get(PAYLOAD_MILITIA, 0))
	_camp_id = int(payload.get(PAYLOAD_CAMP_ID, 0))
	_oob_unit = int(payload.get(PAYLOAD_OOB_UNIT, HudArmyVocab.NO_UNIT))
	_battle = battle
	_attacker_name = String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	_attacker_unit = int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	_field = String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD
	_camp_name = String(payload.get(PAYLOAD_CAMP_NAME, ""))
	_onlooker = bool(payload.get(PAYLOAD_ONLOOKER, false))
	_people_camp = String(payload.get(PAYLOAD_PEOPLE_CAMP, ""))
	_people_attacker = String(payload.get(PAYLOAD_PEOPLE_ATTACKER, ""))
	set_title(HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [_people_camp, _people_attacker] if _onlooker \
		else _title_for(battle, String(payload.get(PAYLOAD_CAMP_NAME, ""))))
	_fit_title()
	_set_title_tags(battle)
	var groups: Array = battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, [])
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	var live := outcome == HudBattleVocab.OUTCOME_ONGOING
	_frames = HudCampStoryVocab.replay_frames(battle, _camp_mine, _my_units)
	_before = HudCampStoryVocab.zero_losses()
	_settle_replay_state(String(payload.get(PAYLOAD_REPLAY_KEY, "")), bool(payload.get(PAYLOAD_REPLAY, false)))
	var body := fresh_body()
	_speed_buttons.clear()
	body.add_child(_build_field(battle))
	body.add_child(_build_log_line())
	body.add_child(_build_transport())
	body.add_child(_build_morale_slot(payload.get(PAYLOAD_MORALE, {})))
	var occupation: Dictionary = payload.get(PAYLOAD_VICTORY, {})
	if not live and not occupation.is_empty():
		body.add_child(_build_victory_block(occupation, int(payload.get(PAYLOAD_TURN, 0))))
	if live:
		var rows := VBoxContainer.new()
		rows.name = "BattleRows"
		rows.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)
		for group_variant in groups:
			var group: Dictionary = group_variant
			if not _draws_row(group):
				continue
			var block := VBoxContainer.new()
			block.name = "Group_" + HudBattleVocab.group_key(group)
			block.add_theme_constant_override("separation", HudBattleVocab.BATTLE_DETAIL_SEPARATION)
			block.add_child(_build_row(group, live))
			block.add_child(_build_detail_row(group, live))
			rows.add_child(block)
		if _camp_mine and not _onlooker and not _field and not _has_drawn_group(groups, HudBattleVocab.GROUP_MILITIA):
			rows.add_child(_build_stayed_home_row())
		body.add_child(rows)
	# The link is NOT a live row: it is in the panel from the first frame, settled or not, so the size never changes.
	if _oob_unit != HudArmyVocab.NO_UNIT and not _onlooker:
		body.add_child(_build_oob_link(_oob_unit))
	_verdict_alpha = 1.0 if is_replay_done() else 0.0
	_overlay.modulate.a = _verdict_alpha
	_apply_time()
	set_process(_playing)
	present()

# ---- the replay's clock ---------------------------------------------------------------------

## Decide where the replay stands for this render: the same key resumes; a new key starts a replay when asked to (and
## there are rounds to play), else shows the end state directly -- which is what a reopen is.
func _settle_replay_state(key: String, replay: bool) -> void:
	_total = float(_frames.size()) * HudCampStoryVocab.REPLAY_ROUND_SECONDS
	if key != "" and key == _anim_key:
		_t = clampf(_t, 0.0, _total)
		return
	_anim_key = key
	var plays := replay and _frames.size() > 0
	_t = latest_turn_start() if plays else _total
	_playing = plays

## Jump to the end and the verdict (a click on the field, the skip button).
func skip_replay() -> void:
	_playing = false
	_t = _total
	_apply_time()
	# A jump to the end is the player asking for the result NOW, so the verdict is there rather than fading in behind the click.
	_verdict_alpha = 1.0
	if _overlay != null:
		_overlay.modulate.a = _verdict_alpha

## Back to the start of the latest turn, playing (the restart button, and play pressed on a finished replay).
func restart_replay() -> void:
	_t = latest_turn_start()
	_playing = true
	_verdict_alpha = 0.0
	if _overlay != null:
		_overlay.modulate.a = 0.0
	_apply_time()
	set_process(true)

## Put the clock at `seconds` and stop (a drag on the timeline).
func set_replay_time(seconds: float) -> void:
	_playing = false
	_t = clampf(seconds, 0.0, _total)
	_apply_time()
	if _overlay != null:
		var target := 1.0 if is_replay_done() else 0.0
		_verdict_alpha = target
		_overlay.modulate.a = target

## Harness hook: show round `index` (0-based) once its losses have landed, without the clock running.
func show_frame(index: int) -> void:
	var landed_at := HudCampStoryVocab.REPLAY_LAND_END
	set_replay_time((float(clampi(index, 0, maxi(_frames.size() - 1, 0))) + landed_at) * HudCampStoryVocab.REPLAY_ROUND_SECONDS)

func _toggle_play() -> void:
	if is_replay_done():
		restart_replay()
		return
	_playing = not _playing
	_apply_time()
	set_process(_playing)

func _choose_speed(speed: int) -> void:
	ClientSettings.set_battle_replay_speed(speed)
	_style_speed_buttons()

## One frame of the whole field from the clock: every count, bar, the round, the log, the verdict's state, the transport.
func _apply_time() -> void:
	if _frames.is_empty() or _field_box == null:
		return
	var at := HudCampStoryVocab.replay_at(_frames, _before, _t)
	var index := int(at["round_index"])
	var frame: Dictionary = _frames[index]
	var done := bool(at["done"])
	var landed := float(at["landed"]) >= 1.0
	_round_number.text = str(int(frame["turn_round"]))
	_round_of.text = HudCampStoryVocab.FIELD_ROUND_OF_FORMAT % int(frame["turn_rounds"])
	_round_caption.text = HudCampStoryVocab.FIELD_TURN_ROUND_CAPTION_FORMAT % int(frame["turn"]) if is_multi_turn() \
		else HudCampStoryVocab.FIELD_ROUND_CAPTION
	for side in [SIDE_YOU, SIDE_THEM]:
		_apply_side(side, at[side], int(frame[side + "_start"]), landed and bool(frame[side + "_broke"]), done)
	if done:
		_log_label.text = HudCampStoryVocab.frame_log(_frames[_frames.size() - 1], _battle)
	elif float(at["into"]) > HudCampStoryVocab.REPLAY_LOG_APPEAR_SHARE:
		_log_label.text = HudCampStoryVocab.frame_log(frame, _battle)
	else:
		_log_label.text = ""
	if _slider != null:
		_slider.set_value_no_signal(_t)
	_marks.current = index
	_marks.queue_redraw()
	_play_glyph.kind = TransportGlyph.PAUSE if _playing else TransportGlyph.PLAY
	_play_glyph.queue_redraw()
	_play_button.tooltip_text = HudCampStoryVocab.TRANSPORT_PAUSE_TIP if _playing else HudCampStoryVocab.TRANSPORT_PLAY_TIP
	_morale_label.modulate.a = 1.0 if done and _morale_label.text != "" else 0.0

func _apply_side(side: String, tally: Dictionary, start: int, broke: bool, done: bool) -> void:
	var nodes: Dictionary = _sides[side]
	var standing := int(tally["standing"])
	var dead := int(tally["dead"])
	var hurt := int(tally["wounded"])
	var flash := int(tally["flash"])
	(nodes["stand"] as Label).text = str(standing)
	(nodes["of"] as Label).text = (HudCampStoryVocab.FIELD_NARROW_STAND_FORMAT if _narrow \
		else HudCampStoryVocab.FIELD_STAND_FORMAT) % start
	var flash_label: Label = nodes["flash"]
	var flashing := flash > 0 and not done
	flash_label.text = HudCampStoryVocab.FIELD_FLASH_FORMAT % flash if flashing else ""
	flash_label.modulate.a = 1.0 if flashing else 0.0
	# The bar is the side as it started; dead people who were not in a group (a camp's non-combatants) can push the sum past the
	# start, so the bar's whole is whichever is larger.
	var whole := float(maxi(maxi(start, standing + dead + hurt), 1))
	var bar: FieldBar = nodes["bar"]
	bar.standing_share = float(standing) / whole
	bar.wounded_share = float(hurt) / whole
	bar.dead_share = float(dead) / whole
	bar.queue_redraw()
	bar.tooltip_text = HudCampStoryVocab.FIELD_BAR_TIP_FORMAT % [standing, dead, hurt]
	var dead_label: Label = nodes["dead"]
	dead_label.text = HudCampStoryVocab.LOSS_DEAD_FORMAT % dead
	dead_label.add_theme_color_override("font_color", HudStyle.INK if dead > 0 else HudStyle.INK_FAINT)
	var hurt_label: Label = nodes["hurt"]
	hurt_label.text = HudCampStoryVocab.LOSS_WOUNDED_FORMAT % hurt
	hurt_label.add_theme_color_override("font_color", HudStyle.WARN if hurt > 0 else HudStyle.INK_FAINT)
	(nodes["broke"] as Label).text = HudCampStoryVocab.FIELD_BROKE if broke else ""

# ---- the field box --------------------------------------------------------------------------

func _build_field(battle: Dictionary) -> Control:
	_sides.clear()
	var box := PanelContainer.new()
	box.name = "FieldBox"
	box.custom_minimum_size = Vector2(0.0,
		HudCampStoryVocab.FIELD_NARROW_HEIGHT if _narrow else HudCampStoryVocab.FIELD_HEIGHT)
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	var chrome := StyleBoxFlat.new()
	chrome.bg_color = HudStyle.GROUND
	chrome.border_color = HudStyle.LINE_SOFT
	chrome.set_border_width_all(1)
	chrome.set_corner_radius_all(HudCampStoryVocab.FIELD_RADIUS)
	box.add_theme_stylebox_override("panel", chrome)
	box.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			skip_replay())
	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for margin in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		pad.add_theme_constant_override(margin,
			HudCampStoryVocab.FIELD_NARROW_PADDING if _narrow else HudCampStoryVocab.FIELD_PADDING)
	box.add_child(pad)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation",
		HudCampStoryVocab.FIELD_NARROW_GAP if _narrow else HudCampStoryVocab.FIELD_GAP)
	pad.add_child(row)
	row.add_child(_build_side(SIDE_YOU, _side_name(battle, true),
		HudCampStoryVocab.side_mix(battle, _camp_mine, _my_units, true)))
	row.add_child(_build_middle())
	row.add_child(_build_side(SIDE_THEM, _side_name(battle, false),
		HudCampStoryVocab.side_mix(battle, _camp_mine, _my_units, false)))
	_overlay = _build_verdict_overlay(battle)
	box.add_child(_overlay)
	_field_box = box
	return box

## What a side is called: an onlooker's two peoples; at the viewer's camp the camp and the attacker; otherwise the side's one
## unit by name, or for the camp under attack the camp.
func _side_name(battle: Dictionary, yours: bool) -> String:
	if _onlooker:
		return _people_camp if yours else _people_attacker
	if _camp_mine and _camp_name != "":
		if yours:
			return _camp_name
		return _attacker_label(battle)
	var named: Array = []
	for group_variant in battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, []):
		var group: Dictionary = group_variant
		if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_UNIT and _mine(group) == yours:
			named.append(_group_label(group))
	if named.size() == 1:
		return String(named[0])
	if not yours and not _field and _camp_name != "":
		return _camp_name
	return HudCampStoryVocab.REPLAY_YOU_FALLBACK if yours else HudCampStoryVocab.REPLAY_THEM_FALLBACK

## The attacker at the viewer's camp: its name, else (a pack) what it is -- `Wolf` -- else the plain fallback.
func _attacker_label(battle: Dictionary) -> String:
	if _attacker_name != "":
		return _attacker_name
	if String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KIND_KEY, "")) != HudBattleVocab.ATTACKER_KIND_UNIT:
		var kind := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KEY, "")).capitalize()
		if kind != "":
			return kind
	return HudCampStoryVocab.REPLAY_THEM_FALLBACK

func _label(text: String, font_size: int, ink: Color, node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

## One side, MIRRORED: its name and mix; the big standing number, "of N standing" and the round's flash; the split bar; the
## dead and wounded in words (and "line broke").
func _build_side(side: String, side_name: String, mix: String) -> Control:
	var yours := side == SIDE_YOU
	var column := VBoxContainer.new()
	column.name = NODE_YOU if yours else NODE_THEM
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", HudCampStoryVocab.FIELD_SIDE_SEPARATION)
	var ink := HudStyle.VOICE_INK if yours else HudStyle.DANGER
	# Narrow, the mix goes under the name, each with the side's whole width.
	var head := BoxContainer.new()
	head.vertical = _narrow
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _narrow:
		head.add_theme_constant_override("separation", 0)
	var name_label := _label(side_name, HudCampStoryVocab.FIELD_NAME_FONT_SIZE, ink, "SideName")
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.clip_text = true
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if yours else HORIZONTAL_ALIGNMENT_RIGHT
	var mix_label := _label(mix, HudCampStoryVocab.FIELD_MIX_FONT_SIZE, HudStyle.INK_FAINT, "SideMix")
	if _narrow:
		mix_label.clip_text = true
		mix_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		mix_label.horizontal_alignment = name_label.horizontal_alignment
		# A tooltip needs the pointer; PASS still hands the field its skip click.
		mix_label.mouse_filter = Control.MOUSE_FILTER_PASS
		mix_label.tooltip_text = mix
	if yours or _narrow:
		head.add_child(name_label)
		head.add_child(mix_label)
	else:
		head.add_child(mix_label)
		head.add_child(name_label)
	column.add_child(head)
	var count := HBoxContainer.new()
	count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count.alignment = BoxContainer.ALIGNMENT_BEGIN if yours else BoxContainer.ALIGNMENT_END
	count.add_theme_constant_override("separation", HudCampStoryVocab.FIELD_SIDE_SEPARATION)
	var stand := _label("", HudCampStoryVocab.FIELD_STAND_FONT_SIZE, HudStyle.INK, "Stand")
	var of_label := _label("", HudCampStoryVocab.FIELD_OF_FONT_SIZE, HudStyle.INK_FAINT, "Of")
	of_label.size_flags_vertical = Control.SIZE_SHRINK_END
	var flash := _label("", HudCampStoryVocab.FIELD_FLASH_FONT_SIZE, HudStyle.DANGER, "Flash")
	flash.size_flags_vertical = Control.SIZE_SHRINK_END
	flash.custom_minimum_size = Vector2(
		HudCampStoryVocab.FIELD_NARROW_FLASH_WIDTH if _narrow else HudCampStoryVocab.FIELD_FLASH_WIDTH, 0.0)
	flash.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if yours else HORIZONTAL_ALIGNMENT_RIGHT
	flash.modulate.a = 0.0
	for node in ([stand, of_label, flash] if yours else [flash, of_label, stand]):
		count.add_child(node)
	column.add_child(count)
	var bar := FieldBar.new()
	bar.name = "Bar"
	bar.right_aligned = not yours
	bar.standing_ink = ink
	bar.wounded_ink = HudStyle.WARN
	bar.dead_ink = ink.darkened(HudCampStoryVocab.FIELD_DEAD_DARKEN) if not yours \
		else HudStyle.DANGER.darkened(HudCampStoryVocab.FIELD_DEAD_DARKEN)
	bar.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.FIELD_BAR_HEIGHT)
	bar.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(bar)
	var words := _build_words_row(yours)
	var dead := _label("", HudCampStoryVocab.FIELD_COUNT_FONT_SIZE, HudStyle.INK, "Dead")
	var hurt := _label("", HudCampStoryVocab.FIELD_COUNT_FONT_SIZE, HudStyle.WARN, "Wounded")
	var broke := _label("", HudCampStoryVocab.FIELD_COUNT_FONT_SIZE, HudStyle.DANGER, "Broke")
	# Wrapping, "line broke" comes last on both sides, so it is the one that takes the second line.
	for node in ([dead, hurt, broke] if yours or _narrow else [broke, dead, hurt]):
		words.add_child(node)
	column.add_child(words)
	_sides[side] = {"stand": stand, "of": of_label, "flash": flash, "bar": bar, "dead": dead, "hurt": hurt, "broke": broke}
	return column

## The row of dead / wounded / "line broke", aligned to its side: one line, or wrapping into the reserved two.
func _build_words_row(yours: bool) -> Container:
	if _narrow:
		var flow := HFlowContainer.new()
		flow.name = "Words"
		flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		flow.alignment = FlowContainer.ALIGNMENT_BEGIN if yours else FlowContainer.ALIGNMENT_END
		flow.add_theme_constant_override("h_separation", HudCampStoryVocab.FIELD_NARROW_COUNT_SEPARATION)
		flow.add_theme_constant_override("v_separation", 0)
		flow.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.FIELD_NARROW_WORDS_HEIGHT)
		return flow
	var row := HBoxContainer.new()
	row.name = "Words"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_BEGIN if yours else BoxContainer.ALIGNMENT_END
	row.add_theme_constant_override("separation", HudCampStoryVocab.FIELD_COUNT_SEPARATION)
	return row

## ROUND, a big number and "of N", between the two sides.
func _build_middle() -> Control:
	var column := VBoxContainer.new()
	column.name = "Round"
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.custom_minimum_size = Vector2(
		HudCampStoryVocab.FIELD_NARROW_MID_WIDTH if _narrow else HudCampStoryVocab.FIELD_MID_WIDTH, 0.0)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	var caption := _label(HudCampStoryVocab.FIELD_ROUND_CAPTION, HudCampStoryVocab.FIELD_ROUND_CAPTION_FONT_SIZE,
		HudStyle.INK_FAINT, "RoundCaption")
	_round_caption = caption
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_round_number = _label("", HudCampStoryVocab.FIELD_ROUND_NUMBER_FONT_SIZE, HudStyle.WARN, "RoundNumber")
	_round_number.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_round_of = _label("", HudCampStoryVocab.FIELD_ROUND_OF_FONT_SIZE, HudStyle.INK_FAINT, "RoundOf")
	_round_of.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for node in [caption, _round_number, _round_of]:
		column.add_child(node)
	return column

## **THE VERDICT IS AN OVERLAY ON THE FIELD BOX**, so it adds nothing under it: the word, its sub-line and the cost in words, fading
## in at the end of the replay.
func _build_verdict_overlay(battle: Dictionary) -> Control:
	var live := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING)) \
		== HudBattleVocab.OUTCOME_ONGOING
	var verdict := HudCampStoryVocab.onlooker_verdict(battle, "" if _field else _camp_name, _people_camp,
		_people_attacker, _my_units) if _onlooker \
		else HudCampStoryVocab.verdict(battle, "" if _field else _camp_name, _camp_mine, _militia, _my_units)
	var overlay := PanelContainer.new()
	overlay.name = "VerdictOverlay"
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chrome := StyleBoxFlat.new()
	chrome.bg_color = Color(HudStyle.GROUND, HudCampStoryVocab.FIELD_OVERLAY_ALPHA)
	chrome.set_corner_radius_all(HudCampStoryVocab.FIELD_RADIUS)
	overlay.add_theme_stylebox_override("panel", chrome)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", HudCampStoryVocab.FIELD_VERDICT_SEPARATION)
	overlay.add_child(column)
	var tally := HudCampStoryVocab.losses(battle, _camp_mine, _my_units)
	var word := _label(String(verdict["head"]), HudCampStoryVocab.FIELD_VERDICT_FONT_SIZE, verdict["color"] as Color,
		"OngoingLine" if live else "OutcomeLine")
	var why := _label(String(verdict["why"]), HudCampStoryVocab.FIELD_VERDICT_SUB_FONT_SIZE, HudStyle.INK_DIM, "VerdictWhy")
	var cost := _label(("\n" if _narrow else HudCampStoryVocab.FIELD_VERDICT_COST_SEPARATOR).join([
		HudCampStoryVocab.cost_line(_side_format(true), int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]),
			int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED])),
		HudCampStoryVocab.cost_line(_side_format(false), int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]),
			int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED]))]),
		HudCampStoryVocab.FIELD_VERDICT_SUB_FONT_SIZE, HudStyle.INK, "VerdictCost")
	for label in [word, why, cost]:
		(label as Label).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		if _narrow:
			(label as Label).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		else:
			(label as Label).clip_text = true
			(label as Label).text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		column.add_child(label)
	overlay.modulate.a = 0.0
	return overlay

## **THE VICTORY CHOICE**: Raid / Raze / Conquer / Withdraw for the unit that took this camp (the same orders, labels and
## tooltips the unit card carried), and the line saying what happens when none is given and how long that takes.
func _build_victory_block(occupation: Dictionary, turn: int) -> Control:
	var block := VBoxContainer.new()
	block.name = HudCampStoryVocab.VICTORY_BLOCK_NAME
	block.add_theme_constant_override("separation", HudBattleVocab.BATTLE_DETAIL_SEPARATION)
	var unit_id := int(occupation.get(HudCampStoryVocab.OCCUPATION_UNIT_KEY, HudArmyVocab.NO_UNIT))
	var row := HBoxContainer.new()
	row.name = HudCampStoryVocab.VICTORY_ORDERS_NAME
	row.add_theme_constant_override("separation", HudArmyVocab.ROW_SEPARATION)
	for order in HudArmyVocab.VICTORY_ORDERS:
		var chosen: String = order
		var button := Button.new()
		button.name = HudCampStoryVocab.VICTORY_BUTTON_PREFIX + chosen
		button.text = String(HudArmyVocab.VICTORY_LABELS[chosen])
		button.tooltip_text = String(HudArmyVocab.VICTORY_TOOLTIPS[chosen])
		button.focus_mode = Control.FOCUS_NONE
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(button, "ghost" if chosen == HudArmyVocab.VICTORY_WITHDRAW else "primary")
		button.pressed.connect(func() -> void: victory_requested.emit(unit_id, chosen))
		row.add_child(button)
	block.add_child(row)
	var default_line := _label(HudCampStoryVocab.VICTORY_DEFAULT_FORMAT % HudCampStoryVocab.decides_text(
		int(occupation.get(HudCampStoryVocab.OCCUPATION_DECIDE_BY_KEY, turn)), turn),
		HudCampStoryVocab.FIELD_VERDICT_SUB_FONT_SIZE, HudStyle.INK_FAINT, HudCampStoryVocab.VICTORY_DEFAULT_NAME)
	if _narrow:
		default_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	block.add_child(default_line)
	return block

# ---- the log line, the transport and the morale slot -------------------------------------------

func _build_log_line() -> Control:
	_log_label = _label("", HudCampStoryVocab.FIELD_LINE_FONT_SIZE, HudStyle.INK_DIM, "Log")
	_log_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_log_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_log_label.clip_text = true
	_log_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_log_label.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.FIELD_LINE_HEIGHT)
	return _log_label

func _build_transport() -> Control:
	var bar := HBoxContainer.new()
	bar.name = "Transport"
	bar.add_theme_constant_override("separation", HudCampStoryVocab.TRANSPORT_SEPARATION)
	_slider = null
	var restart := _transport_button("Restart", TransportGlyph.RESTART, HudCampStoryVocab.TRANSPORT_RESTART_TIP)
	restart.pressed.connect(restart_replay)
	bar.add_child(restart)
	_play_button = _transport_button("PlayPause", TransportGlyph.PLAY, HudCampStoryVocab.TRANSPORT_PLAY_TIP)
	_play_glyph = _play_button.get_child(0)
	_play_button.pressed.connect(_toggle_play)
	bar.add_child(_play_button)
	var skip := _transport_button("Skip", TransportGlyph.SKIP, HudCampStoryVocab.TRANSPORT_SKIP_TIP)
	skip.pressed.connect(skip_replay)
	bar.add_child(skip)
	var timeline := VBoxContainer.new()
	timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_slider = HSlider.new()
	_slider.name = "Timeline"
	_slider.min_value = 0.0
	_slider.max_value = _total
	_slider.step = HudCampStoryVocab.TRANSPORT_SLIDER_STEP
	_slider.focus_mode = Control.FOCUS_NONE
	_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slider.tooltip_text = HudCampStoryVocab.TRANSPORT_TIMELINE_TIP
	HudStyle.apply_slider(_slider)
	_slider.value_changed.connect(func(value: float) -> void: set_replay_time(value))
	timeline.add_child(_slider)
	_marks = RoundMarks.new()
	_marks.name = "RoundMarks"
	_marks.rounds = _frames.map(func(frame: Dictionary) -> Dictionary:
		return {"turn": int(frame["turn"]), "turn_round": int(frame["turn_round"])})
	_marks.multi_turn = is_multi_turn()
	_marks.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.TRANSPORT_MARKS_HEIGHT)
	_marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	timeline.add_child(_marks)
	bar.add_child(timeline)
	var speeds := HBoxContainer.new()
	speeds.name = "Speeds"
	speeds.add_theme_constant_override("separation", 0)
	for speed in HudCampStoryVocab.REPLAY_SPEEDS:
		var button := Button.new()
		button.name = HudCampStoryVocab.REPLAY_SPEED_NODE_FORMAT % int(speed)
		button.text = HudCampStoryVocab.REPLAY_SPEED_MAX_LABEL if int(speed) == HudCampStoryVocab.REPLAY_SPEED_MAX \
			else HudCampStoryVocab.REPLAY_SPEED_FORMAT % int(speed)
		button.tooltip_text = HudCampStoryVocab.REPLAY_SPEED_TOOLTIP
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.TRANSPORT_BUTTON_SIZE.y)
		var chosen: int = speed
		button.pressed.connect(func() -> void: _choose_speed(chosen))
		speeds.add_child(button)
		_speed_buttons[int(speed)] = button
	bar.add_child(speeds)
	_style_speed_buttons()
	return bar

func _style_speed_buttons() -> void:
	var picked: int = ClientSettings.battle_replay_speed
	for speed in _speed_buttons:
		var button: Button = _speed_buttons[speed]
		HudStyle.apply_button(button, "primary" if int(speed) == picked else "ghost")
		button.set_meta("picked", int(speed) == picked)

func _transport_button(node_name: String, glyph_kind: int, tip: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.tooltip_text = tip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = HudCampStoryVocab.TRANSPORT_BUTTON_SIZE
	HudStyle.apply_button(button, "ghost")
	var glyph := TransportGlyph.new()
	glyph.kind = glyph_kind
	glyph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	glyph.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	button.add_child(glyph)
	return button

## The morale slot: its height is reserved from the first frame; the line fades in once the replay has played and only when
## morale moved.
func _build_morale_slot(morale: Dictionary) -> Control:
	var text := ""
	if morale is Dictionary and not (morale as Dictionary).is_empty():
		text = HudCampStoryVocab.COST_MORALE_FORMAT % [
			roundi(float(morale[MORALE_BEFORE_KEY]) * HudCampStoryVocab.GATES_STATUS_PERCENT),
			roundi(float(morale[MORALE_AFTER_KEY]) * HudCampStoryVocab.GATES_STATUS_PERCENT)]
	_morale_label = _label(text, HudCampStoryVocab.MORALE_FONT_SIZE, HudStyle.INK_DIM, "CostMorale")
	_morale_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_morale_label.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.MORALE_HEIGHT)
	_morale_label.modulate.a = 0.0
	return _morale_label

## Narrow, a long title (two peoples' names) trims to the header rather than widening the card; its tooltip has it whole.
func _fit_title() -> void:
	_title_label.clip_text = _narrow
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if _narrow else TextServer.OVERRUN_NO_TRIMMING
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL if _narrow else Control.SIZE_FILL
	_title_label.size_flags_stretch_ratio = HudCampStoryVocab.FIELD_NARROW_TITLE_STRETCH if _narrow else 1.0
	_title_label.mouse_filter = Control.MOUSE_FILTER_PASS if _narrow else Control.MOUSE_FILTER_IGNORE
	_title_label.tooltip_text = _title_label.text if _narrow else ""

## The surprise tags ride the title row (the header line they used to sit on is gone).
func _set_title_tags(battle: Dictionary) -> void:
	for node in _tag_nodes:
		if is_instance_valid(node):
			_header.remove_child(node)
			node.queue_free()
	_tag_nodes.clear()
	var tags: Array = []
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY, false)):
		tags.append(_surprise_tag("SurprisedTag", HudBattleVocab.BATTLE_TAG_SURPRISED,
			HudBattleVocab.BATTLE_TAG_SURPRISED_TOOLTIP))
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY, false)):
		tags.append(_surprise_tag("CaughtUnreadyTag", HudBattleVocab.BATTLE_TAG_CAUGHT_UNREADY,
			HudBattleVocab.BATTLE_TAG_CAUGHT_UNREADY_TOOLTIP))
	var slot := 1
	for tag in tags:
		_header.add_child(tag)
		_header.move_child(tag, slot)
		slot += 1
		_tag_nodes.append(tag)

## The format of one side's cost line and log entry: "Yours: %s" / "Theirs: %s", or the people's name for an onlooker.
func _side_format(yours: bool) -> String:
	if _onlooker:
		return HudCampStoryVocab.people_format(_people_camp if yours else _people_attacker)
	if not yours and HudCampStoryVocab.is_pack_attack(_battle) and HudCampStoryVocab.pack_label(_battle) != "":
		return HudCampStoryVocab.pack_side_format(_battle)
	return HudCampStoryVocab.COST_YOURS_FORMAT if yours else HudCampStoryVocab.COST_THEIRS_FORMAT

## Whether the viewer may order this group: an onlooker never can, whatever side the group is on.
func _controls(group: Dictionary) -> bool:
	return not _onlooker and _mine(group)

## Whether a group draws a live row. A unit group never does (its orders are in the order of battle), and neither does a
## group that started with nobody (#972: show only what the band has).
func _draws_row(group: Dictionary) -> bool:
	if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_UNIT:
		return false
	return float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)) > 0.0

## The one link to the order of battle, where a unit's orders are given and its troops inspected after the fight.
func _build_oob_link(unit_id: int) -> Control:
	var link := Button.new()
	link.name = HudBattleVocab.OOB_LINK_NAME
	link.text = HudBattleVocab.OOB_LINK_TEXT
	link.tooltip_text = HudBattleVocab.OOB_LINK_TOOLTIP
	link.focus_mode = Control.FOCUS_NONE
	link.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	link.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	HudStyle.apply_link_button(link, HudStyle.WARN)
	link.pressed.connect(func() -> void: order_of_battle_requested.emit(unit_id))
	return link

## True when a group of this kind gets a row. A militia group the sim sends with nobody in it draws none, so it must
## not hide the stayed-home row that stands in for it.
func _has_drawn_group(groups: Array, kind: String) -> bool:
	for group in groups:
		var entry: Dictionary = group
		if String(entry.get(HudBattleVocab.GROUP_KIND_KEY, "")) == kind and _draws_row(entry):
			return true
	return false

## The militia did not fight: its row says it stayed home and under which setting, with a link to the setting.
func _build_stayed_home_row() -> Control:
	var row := HBoxContainer.new()
	row.name = "Row_militia_home"
	row.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)
	var who := Label.new()
	who.text = String(HudBattleVocab.GROUP_LABELS[HudBattleVocab.GROUP_MILITIA])
	who.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_ROW_LABEL_WIDTH, 0.0)
	who.add_theme_font_size_override("font_size", HudBattleVocab.CARD_ROW_FONT_SIZE)
	who.add_theme_color_override("font_color", HudStyle.INK)
	row.add_child(who)
	var word := Label.new()
	word.name = "StayedHome"
	word.text = HudCampStoryVocab.MILITIA_STAYED_HOME_FORMAT % _militia
	word.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	word.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(word)
	var link := Button.new()
	link.name = "MilitiaSettingLink"
	link.text = HudCampStoryVocab.MILITIA_SETTING_LINK
	link.tooltip_text = HudCampStoryVocab.MILITIA_SETTING_TOOLTIP
	link.focus_mode = Control.FOCUS_NONE
	link.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	HudStyle.apply_link_button(link, HudStyle.WARN)
	link.pressed.connect(func() -> void: militia_setting_requested.emit(_camp_id))
	row.add_child(link)
	return row

# ---- whose group is it -----------------------------------------------------------

## A unit marching on a camp is titled by the camp it fights at; a pack at the viewer's camp is titled by its animals
## ("GREY WOLVES AT THE CAMP"), or keeps the panel's plain title when the wire named none.
func _title_for(battle: Dictionary, camp_name: String) -> String:
	if _field:
		return HudBattleVocab.BATTLE_FIELD_TITLE
	var unit_attack := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KIND_KEY, "")) \
		== HudBattleVocab.ATTACKER_KIND_UNIT
	if unit_attack and camp_name != "":
		return HudBattleVocab.BATTLE_TITLE_FORMAT % camp_name.to_upper()
	var animals := HudCampStoryVocab.pack_label(battle) if HudCampStoryVocab.is_pack_attack(battle) else ""
	if animals != "":
		return HudBattleVocab.BATTLE_TITLE_PACK_FORMAT % animals.to_upper()
	return HudBattleVocab.BATTLE_TITLE

## Whether the viewer's people fields this group: the camp's army and militia when the camp is the
## viewer's, a unit group when the unit is one of the viewer's. The pack is never the viewer's.
func _mine(group: Dictionary) -> bool:
	match String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")):
		HudBattleVocab.GROUP_PACK:
			return false
		HudBattleVocab.GROUP_UNIT:
			return _my_units.has(int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0)))
	return _camp_mine

func _group_label(group: Dictionary) -> String:
	var kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
	if kind == HudBattleVocab.GROUP_UNIT:
		var unit_id := int(group.get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))
		if _my_units.has(unit_id):
			return String(_my_units[unit_id])
		# The group names its own unit; the attacker's name and "Their force" are only fallbacks for an empty one.
		var own_name := String(group.get(HudBattleVocab.GROUP_UNIT_NAME_KEY, "")).strip_edges()
		if own_name != "":
			return own_name
		if _field:
			if _attacker_name != "" and unit_id == _attacker_unit:
				return _attacker_name
			return HudBattleVocab.BATTLE_FIELD_THEIR_FORCE
		if _attacker_name != "":
			return _attacker_name
	if not _camp_mine and HudBattleVocab.GROUP_LABELS_THEIRS.has(kind):
		return String(HudBattleVocab.GROUP_LABELS_THEIRS[kind])
	return String(HudBattleVocab.GROUP_LABELS.get(kind, kind.capitalize()))

## In the open `camp_taken` reads "the attacking side prevailed" and `camp_held` "the other side held";
## the viewer is told which of those is THEIR win or loss.
func _viewer_prevailed(battle: Dictionary, groups: Array, outcome: String) -> bool:
	var attacker := int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	if attacker == 0:
		for group_variant in groups:
			var id := int((group_variant as Dictionary).get(HudBattleVocab.GROUP_UNIT_ID_KEY, 0))
			if id != 0 and (attacker == 0 or id < attacker):
				attacker = id
	var attacker_mine := _my_units.has(attacker)
	return attacker_mine == (outcome == HudBattleVocab.OUTCOME_CAMP_TAKEN)

func _field_outcome_line(battle: Dictionary, groups: Array, outcome: String) -> String:
	if outcome == HudBattleVocab.OUTCOME_SPARED:
		return HudBattleVocab.BATTLE_FIELD_SPARED
	return HudBattleVocab.BATTLE_FIELD_WON if _viewer_prevailed(battle, groups, outcome) \
		else HudBattleVocab.BATTLE_FIELD_LOST

func _field_outcome_ink(battle: Dictionary, groups: Array, outcome: String) -> Color:
	if outcome == HudBattleVocab.OUTCOME_SPARED:
		return HudStyle.WARN
	return HudStyle.HEALTHY if _viewer_prevailed(battle, groups, outcome) else HudStyle.DANGER

func _surprise_tag(node_name: String, text: String, tip: String) -> Label:
	var tag := Label.new()
	tag.name = node_name
	tag.text = text
	tag.add_theme_font_size_override("font_size", HudBattleVocab.BATTLE_TAG_FONT_SIZE)
	tag.add_theme_color_override("font_color", HudStyle.WARN)
	HudWidgets.set_label_tooltip(tag, tip)
	return tag

func _outcome_ink(outcome: String) -> Color:
	match outcome:
		HudBattleVocab.OUTCOME_CAMP_HELD:
			return HudStyle.HEALTHY
		HudBattleVocab.OUTCOME_CAMP_TAKEN:
			return HudStyle.DANGER
	return HudStyle.WARN

# ---- one group's row ----------------------------------------------------------

func _build_row(group: Dictionary, live: bool) -> Control:
	var kind := HudBattleVocab.group_key(group)
	var ours := _mine(group)
	var broken := bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false))
	var standing := float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0))
	var down := standing <= 0.0
	var row := HBoxContainer.new()
	row.name = "Row_" + kind
	row.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)

	var who := Label.new()
	who.text = _group_label(group)
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	HudWidgets.set_label_tooltip(who, who.text)
	who.custom_minimum_size = Vector2(_row_label_width(), 0.0)
	who.add_theme_font_size_override("font_size", HudBattleVocab.CARD_ROW_FONT_SIZE)
	who.add_theme_color_override("font_color", HudStyle.INK)
	row.add_child(who)

	var where := Label.new()
	where.text = HudCampStoryVocab.BATTLE_HOLDING
	where.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_WHERE_WIDTH, 0.0)
	where.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	where.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	HudWidgets.set_label_tooltip(where, HudCampStoryVocab.BATTLE_HOLDING_TOOLTIP)
	row.add_child(where)

	row.add_child(_build_bar(group, kind))

	var broken_tip := ""
	if down or broken:
		broken_tip = HudBattleVocab.BATTLE_BROKEN_TOOLTIP_DOWN if down \
			else (HudBattleVocab.BATTLE_BROKEN_TOOLTIP_OURS if ours else HudBattleVocab.BATTLE_BROKEN_TOOLTIP_THEIRS)
	row.add_child(_mark_slot(HudBattleVocab.BATTLE_MARK_BROKEN, HudBattleVocab.BATTLE_MARK_BROKEN_GLYPH,
		broken_tip, HudStyle.DANGER if ours else HudStyle.HEALTHY, broken_tip != ""))
	row.add_child(_build_pursue_slot(group, kind, live and not broken and not down))

	if live and ours and not _onlooker and _orders_for(group).size() > 0:
		row.add_child(_build_orders(kind, _orders_for(group), String(group.get(HudBattleVocab.GROUP_ORDER_KEY,
			HudBattleVocab.ORDER_HOLD)), not (broken or down)))
	return row

func _row_label_width() -> float:
	return HudBattleVocab.BATTLE_ROW_LABEL_NARROW_WIDTH if _narrow else HudBattleVocab.BATTLE_ROW_LABEL_WIDTH

## The orders a group of the viewer's can be given: a unit has all three, like the army.
func _orders_for(group: Dictionary) -> Array:
	var kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
	return HudBattleVocab.ORDERS_BY_GROUP.get(kind, [])

## The line under a group's row: its skill tier word, its tiredness (a thin bar, amber past half) and,
## for the army and militia, its front order. The pack has no skill tier word and no front order to give.
func _build_detail_row(group: Dictionary, live: bool) -> Control:
	var kind := HudBattleVocab.group_key(group)
	var row := HBoxContainer.new()
	row.name = "Detail_" + kind
	row.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)
	var skill := Label.new()
	skill.name = "SkillWord_" + kind
	var tier := String(group.get(HudBattleVocab.GROUP_SKILL_TIER_KEY, ""))
	skill.text = HudCampStoryVocab.BATTLE_SKILL_FORMAT % String(HudBattleVocab.SKILL_LABELS.get(tier, "")) \
		if tier != "" and String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) != HudBattleVocab.GROUP_PACK else ""
	skill.custom_minimum_size = Vector2(_row_label_width() + HudBattleVocab.BATTLE_WHERE_WIDTH
		+ HudBattleVocab.BATTLE_ROW_SEPARATION, 0.0)
	skill.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	skill.add_theme_color_override("font_color", HudStyle.INK_DIM)
	row.add_child(skill)
	var tired := float(group.get(HudBattleVocab.GROUP_TIREDNESS_KEY, 0.0))
	var bar := TirednessBar.new()
	bar.name = "Tired_" + kind
	bar.share = tired
	bar.ink = HudStyle.WARN if tired > HudBattleVocab.BATTLE_TIRED_WARN_SHARE else HudStyle.INK_DIM
	bar.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_TIRED_BAR_MIN_WIDTH, HudBattleVocab.BATTLE_TIRED_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.tooltip_text = HudBattleVocab.BATTLE_TIRED_TOOLTIP_FORMAT % roundi(
		tired * HudBattleVocab.BATTLE_TIRED_PERCENT_SCALE)
	row.add_child(bar)
	if live and _controls(group) and _orders_for(group).size() > 0:
		var broken := bool(group.get(HudBattleVocab.GROUP_BROKEN_KEY, false))
		var down := float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0)) <= 0.0
		row.add_child(_build_fronts(kind, String(group.get(HudBattleVocab.GROUP_FRONT_KEY,
			HudBattleVocab.FRONT_STRIKE_HARD)), live and not (broken or down)))
	return row

func _build_fronts(kind: String, current: String, enabled: bool) -> Control:
	var box := HBoxContainer.new()
	box.name = "Fronts_" + kind
	box.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ORDER_SEPARATION)
	for front in HudBattleVocab.FRONTS:
		var button := Button.new()
		button.name = "Front_%s_%s" % [kind, front]
		button.text = String(HudBattleVocab.FRONT_LABELS[front])
		button.tooltip_text = HudBattleVocab.BATTLE_FRONT_TOOLTIP_PREFIX + String(HudBattleVocab.FRONT_TOOLTIPS[front])
		button.focus_mode = Control.FOCUS_NONE
		button.disabled = not enabled
		HudStyle.apply_button(button, "primary" if front == current else "ghost")
		HudWidgets.trim_button_padding(button, HudWorkVocab.WORK_STEPPER_PADDING_V)
		var chosen: String = front
		button.pressed.connect(func() -> void: front_requested.emit(kind, chosen))
		box.add_child(button)
	return box

func _build_bar(group: Dictionary, kind: String) -> Control:
	var start := maxf(float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0)), 1.0)
	var standing := float(group.get(HudBattleVocab.GROUP_STANDING_KEY, 0.0))
	var wounded := float(group.get(HudBattleVocab.GROUP_WOUNDED_KEY, 0.0))
	var killed := float(group.get(HudBattleVocab.GROUP_KILLED_KEY, 0.0))
	var bar := BattleBar.new()
	bar.name = "Bar_" + kind
	bar.custom_minimum_size = Vector2(
		HudBattleVocab.BATTLE_BAR_NARROW_MIN_WIDTH if _narrow else HudBattleVocab.BATTLE_BAR_MIN_WIDTH,
		HudBattleVocab.BATTLE_BAR_HEIGHT)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fighting_ink := _fighting_ink(group)
	bar.standing_share = standing / start
	bar.wounded_share = wounded / start
	bar.dead_share = killed / start
	bar.standing_ink = fighting_ink
	bar.wounded_ink = HudStyle.WARN
	bar.dead_ink = HudStyle.DANGER if _mine(group) \
		else fighting_ink.darkened(HudBattleVocab.BATTLE_DEAD_DARKEN)
	bar.tick_share = -1.0
	var tip := HudBattleVocab.BATTLE_BAR_TOOLTIP_FORMAT % [
		_group_label(group), roundi(standing), roundi(start),
		roundi(wounded), roundi(killed)]
	if group.has(HudBattleVocab.GROUP_BREAK_POINT_KEY):
		var share := clampf(float(group[HudBattleVocab.GROUP_BREAK_POINT_KEY]), 0.0, 1.0)
		bar.tick_share = 1.0 - share
		tip += HudBattleVocab.BATTLE_BAR_TOOLTIP_BREAK_FORMAT % ceili(share * start)
	bar.tooltip_text = tip
	return bar

func _fighting_ink(group: Dictionary) -> Color:
	if not _mine(group):
		return HudStyle.DANGER
	if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_MILITIA:
		return HudStyle.VOICE_INK
	return HudStyle.INK

## A fixed-width slot holding one icon mark (or nothing), so every row's marks line up whether or not
## the mark shows. `HudSprites` supplies the art; the glyph is the fallback when the PNG is missing.
func _mark_slot(mark_id: String, glyph: String, tip: String, ink: Color, shown: bool) -> Control:
	var slot := Control.new()
	slot.name = "Mark_" + mark_id
	slot.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_MARK_BOX, HudBattleVocab.BATTLE_MARK_BOX)
	if not shown:
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return slot
	var icon := HudWidgets.build_marker_icon(HudSprites.for_mark(mark_id), glyph,
		HudBattleVocab.BATTLE_MARK_BOX, HudBattleVocab.BATTLE_MARK_FONT_SIZE, ink)
	icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	slot.add_child(icon)
	slot.tooltip_text = tip
	slot.mouse_filter = Control.MOUSE_FILTER_PASS
	return slot

func _build_pursue_slot(group: Dictionary, kind: String, can_set: bool) -> Control:
	var on := bool(group.get(HudBattleVocab.GROUP_PURSUE_KEY, false))
	if not _controls(group):
		var fixed := _mark_slot(HudBattleVocab.BATTLE_MARK_PURSUE, HudBattleVocab.BATTLE_MARK_PURSUE_GLYPH,
			HudBattleVocab.BATTLE_PURSUE_TOOLTIP_FIXED, HudStyle.INK_DIM, on)
		return fixed
	if String(group.get(HudBattleVocab.GROUP_KIND_KEY, "")) == HudBattleVocab.GROUP_MILITIA:
		var held := _mark_slot(HudBattleVocab.BATTLE_MARK_PURSUE, HudBattleVocab.BATTLE_MARK_PURSUE_GLYPH,
			HudBattleVocab.BATTLE_PURSUE_TOOLTIP_MILITIA, HudStyle.INK_FAINT, true)
		held.modulate.a = HudBattleVocab.BATTLE_MARK_OFF_ALPHA
		return held
	var button := Button.new()
	button.name = "Pursue_" + kind
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_MARK_BOX, HudBattleVocab.BATTLE_MARK_BOX)
	button.tooltip_text = HudBattleVocab.BATTLE_PURSUE_TOOLTIP_ON if on else HudBattleVocab.BATTLE_PURSUE_TOOLTIP_OFF
	var texture := HudSprites.for_mark(HudBattleVocab.BATTLE_MARK_PURSUE)
	if texture != null:
		button.icon = texture
		button.expand_icon = true
	else:
		button.text = HudBattleVocab.BATTLE_MARK_PURSUE_GLYPH
		button.add_theme_font_size_override("font_size", HudBattleVocab.BATTLE_MARK_FONT_SIZE)
	if not on:
		button.modulate.a = HudBattleVocab.BATTLE_MARK_OFF_ALPHA
	button.disabled = not can_set
	button.pressed.connect(func() -> void: pursue_requested.emit(kind, not on))
	return button

func _build_orders(kind: String, orders: Array, current: String, enabled: bool) -> Control:
	var box := HBoxContainer.new()
	box.name = "Orders_" + kind
	box.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ORDER_SEPARATION)
	for order in orders:
		var button := Button.new()
		button.name = "Order_%s_%s" % [kind, order]
		button.text = String(HudBattleVocab.ORDER_LABELS[order])
		button.tooltip_text = String((HudBattleVocab.ORDER_TOOLTIPS_UNIT if HudBattleVocab.is_unit_key(kind)
			else HudBattleVocab.ORDER_TOOLTIPS)[order])
		button.focus_mode = Control.FOCUS_NONE
		button.disabled = not enabled
		HudStyle.apply_button(button, "primary" if order == current else "ghost")
		HudWidgets.trim_button_padding(button, HudWorkVocab.WORK_STEPPER_PADDING_V)
		var chosen: String = order
		button.pressed.connect(func() -> void: order_requested.emit(kind, chosen))
		box.add_child(button)
	return box

## The strength bar: standing, then wounded, then dead, each a share of the group's STARTING count,
## with an optional white tick where the group breaks.
class BattleBar extends Control:
	var standing_share := 0.0
	var wounded_share := 0.0
	var dead_share := 0.0
	var standing_ink := Color.WHITE
	var wounded_ink := Color.WHITE
	var dead_ink := Color.WHITE
	var tick_share := -1.0

	func _draw() -> void:
		var width := size.x
		var height := size.y
		draw_rect(Rect2(0.0, 0.0, width, height), HudStyle.LINE_SOFT)
		var x := 0.0
		for segment in [[standing_share, standing_ink], [wounded_share, wounded_ink]]:
			var w := clampf(float(segment[0]), 0.0, 1.0) * width
			draw_rect(Rect2(x, 0.0, w, height), segment[1] as Color)
			x += w
		var dead_w := clampf(dead_share, 0.0, 1.0) * width
		draw_rect(Rect2(width - dead_w, 0.0, dead_w, height), dead_ink)
		if tick_share >= 0.0:
			draw_rect(Rect2(tick_share * width - HudBattleVocab.BATTLE_TICK_WIDTH * 0.5, 0.0,
				HudBattleVocab.BATTLE_TICK_WIDTH, height), HudStyle.INK)


## The thin tiredness bar: fresh on the left, filled toward spent on the right.
class TirednessBar extends Control:
	var share := 0.0
	var ink := Color.WHITE

	func _draw() -> void:
		draw_rect(Rect2(0.0, 0.0, size.x, size.y), HudStyle.LINE_SOFT)
		draw_rect(Rect2(0.0, 0.0, clampf(share, 0.0, 1.0) * size.x, size.y), ink)


## The field box's split bar: standing, then wounded, then dead, each a share of the side's whole, from the side's OUTER edge
## in (`right_aligned` mirrors it for the other side). Any size of side is one bar.
class FieldBar extends Control:
	var standing_share := 0.0
	var wounded_share := 0.0
	var dead_share := 0.0
	var standing_ink := Color.WHITE
	var wounded_ink := Color.WHITE
	var dead_ink := Color.WHITE
	var right_aligned := false

	func _draw() -> void:
		var track := StyleBoxFlat.new()
		track.bg_color = HudStyle.LINE_SOFT
		track.set_corner_radius_all(HudCampStoryVocab.FIELD_BAR_RADIUS)
		draw_style_box(track, Rect2(Vector2.ZERO, size))
		var from_edge := 0.0
		for segment in [[standing_share, standing_ink], [wounded_share, wounded_ink], [dead_share, dead_ink]]:
			var width := clampf(float(segment[0]), 0.0, 1.0) * size.x
			if width <= 0.0:
				continue
			var x := size.x - from_edge - width if right_aligned else from_edge
			draw_rect(Rect2(x, 0.0, width, size.y), segment[1] as Color)
			from_edge += width

## An icon-only transport glyph drawn in the button's ink (no texture): restart, play, pause, skip-to-end.
class TransportGlyph extends Control:
	const RESTART := 0
	const PLAY := 1
	const PAUSE := 2
	const SKIP := 3
	## Each glyph is drawn in the unit square, then scaled to `TRANSPORT_GLYPH_SIZE`.
	const PLAY_POINTS := [Vector2(0.2, 0.1), Vector2(0.95, 0.5), Vector2(0.2, 0.9)]
	const PAUSE_BARS := [Rect2(0.15, 0.1, 0.28, 0.8), Rect2(0.57, 0.1, 0.28, 0.8)]
	const SKIP_POINTS := [[Vector2(0.05, 0.1), Vector2(0.55, 0.5), Vector2(0.05, 0.9)],
		[Vector2(0.5, 0.1), Vector2(0.95, 0.5), Vector2(0.5, 0.9)]]
	const RESTART_CENTRE := Vector2(0.5, 0.5)
	const RESTART_RADIUS := 0.36
	const RESTART_START := -PI * 0.5
	const RESTART_END := PI
	const RESTART_ARC_POINTS := 24
	const RESTART_HEAD_LENGTH := 0.26
	const RESTART_HEAD_HALF_WIDTH := 0.16
	var kind := PLAY

	func _draw() -> void:
		var edge := HudCampStoryVocab.TRANSPORT_GLYPH_SIZE
		var origin := (size - Vector2(edge, edge)) * 0.5
		var ink := HudStyle.INK
		match kind:
			PLAY:
				draw_colored_polygon(_scaled(PLAY_POINTS, origin, edge), ink)
			PAUSE:
				for bar in PAUSE_BARS:
					var rect := bar as Rect2
					draw_rect(Rect2(origin + rect.position * edge, rect.size * edge), ink)
			SKIP:
				for triangle in SKIP_POINTS:
					draw_colored_polygon(_scaled(triangle, origin, edge), ink)
			RESTART:
				var centre := origin + RESTART_CENTRE * edge
				var radius := RESTART_RADIUS * edge
				draw_arc(centre, radius, RESTART_START, RESTART_END, RESTART_ARC_POINTS, ink,
					HudCampStoryVocab.TRANSPORT_GLYPH_WIDTH, true)
				var tip_at := centre + Vector2(cos(RESTART_END), sin(RESTART_END)) * radius
				var along := Vector2(-sin(RESTART_END), cos(RESTART_END))
				var across := Vector2(cos(RESTART_END), sin(RESTART_END))
				var half := RESTART_HEAD_HALF_WIDTH * edge
				draw_colored_polygon(PackedVector2Array([tip_at + along * RESTART_HEAD_LENGTH * edge,
					tip_at + across * half, tip_at - across * half]), ink)

	func _scaled(points: Array, origin: Vector2, edge: float) -> PackedVector2Array:
		var out := PackedVector2Array()
		for point in points:
			out.append(origin + (point as Vector2) * edge)
		return out

## The timeline's marks over the WHOLE fight: a tick (in the top band, above the labels) at the start of every round and, once the fight spans more than one turn,
## a stronger divider at every turn boundary after the first (all always drawn). Labels are placed GREEDILY by priority --
## the lit mark (always labelled, nudged in from the right edge if need be), then each turn's first mark "T<turn> · R1" left
## to right, then the stride-thinned round labels "R1 R2 ..." -- and a label is skipped when its extent (measured text width
## plus `TRANSPORT_MARK_LABEL_GAP`) would overlap one already placed or run past the control's edge, so a long fight of one
## round a turn never piles its turn labels up.
class RoundMarks extends Control:
	## One `{turn, turn_round}` per frame.
	var rounds: Array = []
	var multi_turn := false
	var current := 0
	## What the last draw did, for the harness: the placed labels and the indices of the dividers drawn.
	var placed_labels: Array = []
	var drawn_dividers: Array = []
	## Where the tick band ends and the label band begins (y), as last drawn.
	var tick_bottom := 0.0
	var label_top := 0.0

	## The labels to draw, `[{index, x, width, text, lit, turn}]`, for marks over `width` pixels. Pure: a function of the marks
	## and the font, so the harness can place labels without a render.
	static func place_labels(marks: Array, multi_turn_fight: bool, lit_index: int, width: float, font: Font, font_size: int) -> Array:
		var count := marks.size()
		var stride := maxi(ceili(float(count) / float(HudCampStoryVocab.TRANSPORT_MAX_LABELLED_MARKS)), 1)
		var span := width / float(maxi(count, 1))
		var candidates: Array = []
		for index in range(count):
			var mark: Dictionary = marks[index]
			var turn_start := multi_turn_fight and int(mark["turn_round"]) == 1
			var lit := index == lit_index
			if index % stride != 0 and not lit and not turn_start:
				continue
			var text := HudCampStoryVocab.TURN_MARK_FORMAT % [int(mark["turn"]), int(mark["turn_round"])] if turn_start \
				else HudCampStoryVocab.ROUND_MARK_FORMAT % int(mark["turn_round"])
			var text_width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
			var priority := 0 if lit else (1 if turn_start else 2)
			candidates.append({"index": index, "x": span * float(index) + HudCampStoryVocab.TRANSPORT_MARK_PAD,
				"width": text_width, "text": text, "lit": lit, "turn": turn_start, "priority": priority})
		candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if int(a["priority"]) != int(b["priority"]):
				return int(a["priority"]) < int(b["priority"])
			return int(a["index"]) < int(b["index"]))
		var placed: Array = []
		for candidate in candidates:
			var label: Dictionary = candidate
			var left := float(label["x"])
			if bool(label["lit"]):
				left = clampf(left, 0.0, maxf(width - float(label["width"]), 0.0))
				label["x"] = left
			var right := left + float(label["width"]) + HudCampStoryVocab.TRANSPORT_MARK_LABEL_GAP
			var fits := bool(label["lit"]) or left + float(label["width"]) <= width
			for other_variant in placed:
				var other: Dictionary = other_variant
				var other_right := float(other["x"]) + float(other["width"]) + HudCampStoryVocab.TRANSPORT_MARK_LABEL_GAP
				if left < other_right and float(other["x"]) < right:
					fits = false
					break
			if fits:
				placed.append(label)
		return placed

	func _draw() -> void:
		var count := rounds.size()
		placed_labels = []
		drawn_dividers = []
		if count == 0:
			return
		var font := get_theme_default_font()
		var font_size := HudCampStoryVocab.TRANSPORT_MARKS_FONT_SIZE
		var span := size.x / float(count)
		tick_bottom = HudCampStoryVocab.TRANSPORT_MARK_TICK_HEIGHT
		label_top = size.y - 1.0 - font.get_ascent(font_size)
		for index in range(count):
			var mark: Dictionary = rounds[index]
			var turn_start := multi_turn and int(mark["turn_round"]) == 1
			var x := span * float(index)
			if turn_start and index > 0:
				draw_line(Vector2(x, 0.0), Vector2(x, tick_bottom), HudStyle.INK_DIM, HudCampStoryVocab.TRANSPORT_TURN_DIVIDER_WIDTH)
				drawn_dividers.append(index)
			else:
				draw_line(Vector2(x, 0.0), Vector2(x, tick_bottom), HudStyle.LINE, 1.0)
		placed_labels = place_labels(rounds, multi_turn, current, size.x, font, font_size)
		for label_variant in placed_labels:
			var label: Dictionary = label_variant
			draw_string(font, Vector2(float(label["x"]), size.y - 1.0), String(label["text"]), HORIZONTAL_ALIGNMENT_LEFT,
				-1.0, font_size, HudStyle.WARN if bool(label["lit"]) else HudStyle.INK_FAINT)
