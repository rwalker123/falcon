class_name BattleReplayOverlay
extends Control

## **THE BATTLE REPLAY** (`docs/plan_battles.md`, "Camp under attack"): when a turn resolves with a battle the viewer is
## in, a centred overlay replays what the sim wrote in `BattleState.roundLog`, about a second a round -- two sides of
## figures dropping, a holding bar each, one log line per round -- then a big verdict and ONE line saying why. A click
## skips to the verdict; "See what it cost" closes it. A battle that fought one round still plays.
##
## A view over a model (`play`): the frames and the verdict come from `HudCampStoryVocab`, so this node holds no battle
## state of its own. The frame it shows is `show_frame(index)`, which the clock calls and a harness can call directly.

signal cost_requested
signal finished_playing

const M_TITLE := "title"
const M_YOU_NAME := "you_name"
const M_THEM_NAME := "them_name"
const M_FRAMES := "frames"
const M_VERDICT := "verdict"

var _model: Dictionary = {}
var _frames: Array = []
var _index := -1
var _clock := 0.0
var _done := false

var _round_label: Label = null
var _log_label: Label = null
var _you_figures: FigureRow = null
var _them_figures: FigureRow = null
var _you_hold: HoldBar = null
var _them_hold: HoldBar = null
var _you_hold_label: Label = null
var _them_hold_label: Label = null
var _verdict_box: VBoxContainer = null
var _skip_hint: Label = null

func _ready() -> void:
	name = "BattleReplayOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = HudCampStoryVocab.CHIP_Z
	set_process(false)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not _done:
		skip()

func _process(delta: float) -> void:
	if _done:
		return
	_clock += delta
	if _clock >= HudCampStoryVocab.REPLAY_ROUND_SECONDS:
		_clock = 0.0
		_step()

func is_done() -> bool:
	return _done

func frame_index() -> int:
	return _index

## Build the card and start the clock. `model` carries the title, the two side names, the frames and the verdict.
func play(model: Dictionary) -> void:
	_model = model
	_frames = model.get(M_FRAMES, [])
	_done = false
	_index = -1
	_clock = 0.0
	for child in get_children():
		child.queue_free()
		remove_child(child)
	var scrim := ColorRect.new()
	scrim.color = Color(HudStyle.GROUND_2.darkened(0.6), HudCampStoryVocab.REPLAY_SCRIM_ALPHA)
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var card := PanelContainer.new()
	card.name = "ReplayCard"
	card.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_CARD_WIDTH, 0.0)
	var box := HudStyle.card_stylebox()
	box.bg_color = HudStyle.PANEL_SOLID
	box.set_corner_radius_all(HudCampStoryVocab.CARD_RADIUS + 2)
	box.set_content_margin_all(HudCampStoryVocab.CARD_PADDING * 2)
	card.add_theme_stylebox_override("panel", box)
	center.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	card.add_child(column)
	var title := _label(String(model.get(M_TITLE, "")), HudCampStoryVocab.TITLE_FONT_SIZE, HudStyle.INK_DIM, "Title")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", HudCampStoryVocab.CARD_PADDING)
	column.add_child(sides)
	var you := _build_side(String(model.get(M_YOU_NAME, HudCampStoryVocab.REPLAY_YOU_FALLBACK)), true)
	sides.add_child(you)
	_round_label = _label(HudCampStoryVocab.REPLAY_VS, HudCampStoryVocab.REPLAY_ROUND_FONT_SIZE, HudStyle.WARN, "Round")
	_round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sides.add_child(_round_label)
	sides.add_child(_build_side(String(model.get(M_THEM_NAME, HudCampStoryVocab.REPLAY_THEM_FALLBACK)), false))
	_log_label = _label("", HudCampStoryVocab.BODY_FONT_SIZE, HudStyle.INK_DIM, "Log")
	_log_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_log_label.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.REPLAY_FIGURE_SIZE.y)
	column.add_child(_log_label)
	_verdict_box = VBoxContainer.new()
	_verdict_box.name = "Verdict"
	_verdict_box.visible = false
	_verdict_box.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	column.add_child(_verdict_box)
	_skip_hint = _label(HudCampStoryVocab.REPLAY_SKIP_HINT, HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT, "SkipHint")
	_skip_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_skip_hint)
	_build_verdict(model.get(M_VERDICT, {}))
	show_frame(0)
	set_process(true)

func _build_side(side_name: String, yours: bool) -> Control:
	var column := VBoxContainer.new()
	column.name = "You" if yours else "Them"
	column.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_SIDE_WIDTH, 0.0)
	var name_label := _label(side_name, HudCampStoryVocab.REPLAY_NAME_FONT_SIZE,
		HudStyle.VOICE_INK if yours else HudStyle.DANGER, "SideName")
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if yours else HORIZONTAL_ALIGNMENT_RIGHT
	column.add_child(name_label)
	var figures := FigureRow.new()
	figures.name = "Figures"
	figures.ink = HudStyle.VOICE_INK if yours else HudStyle.DANGER
	figures.right_aligned = not yours
	figures.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_SIDE_WIDTH,
		HudCampStoryVocab.REPLAY_FIGURE_SIZE.y * 2.0 + HudCampStoryVocab.REPLAY_FIGURE_GAP)
	column.add_child(figures)
	var hold := HoldBar.new()
	hold.name = "Hold"
	hold.ink = figures.ink
	hold.right_aligned = not yours
	hold.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.REPLAY_HOLD_BAR_HEIGHT)
	column.add_child(hold)
	var hold_label := _label("", HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM, "HoldLabel")
	hold_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if yours else HORIZONTAL_ALIGNMENT_RIGHT
	column.add_child(hold_label)
	if yours:
		_you_figures = figures
		_you_hold = hold
		_you_hold_label = hold_label
	else:
		_them_figures = figures
		_them_hold = hold
		_them_hold_label = hold_label
	return column

func _build_verdict(verdict: Dictionary) -> void:
	var head := _label(String(verdict.get("head", "")), HudCampStoryVocab.REPLAY_VERDICT_FONT_SIZE,
		verdict.get("color", HudStyle.INK) as Color, "VerdictHead")
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_verdict_box.add_child(head)
	var why := _label(String(verdict.get("why", "")), HudCampStoryVocab.BODY_FONT_SIZE + 1, HudStyle.INK, "VerdictWhy", true)
	why.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_CARD_WIDTH - 4.0 * HudCampStoryVocab.CARD_PADDING, 0.0)
	why.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_verdict_box.add_child(why)
	var cost := Button.new()
	cost.name = "SeeCost"
	cost.text = HudCampStoryVocab.REPLAY_SEE_COST
	cost.focus_mode = Control.FOCUS_NONE
	cost.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	cost.add_theme_font_size_override("font_size", HudCampStoryVocab.BODY_FONT_SIZE + 1)
	HudStyle.apply_button(cost, "primary")
	cost.pressed.connect(func() -> void: cost_requested.emit())
	_verdict_box.add_child(cost)

func _label(text: String, font_size: int, ink: Color, node_name: String, wrap: bool = false) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _step() -> void:
	if _index + 1 < _frames.size():
		show_frame(_index + 1)
	else:
		_finish()

## Jump to the last round and the verdict.
func skip() -> void:
	if _frames.size() > 0:
		show_frame(_frames.size() - 1)
	_finish()

func _finish() -> void:
	if _done:
		return
	_done = true
	set_process(false)
	_verdict_box.visible = true
	_skip_hint.visible = false
	finished_playing.emit()

## Show round `index` of the replay (0-based): the figures, the holding bars and the log line.
func show_frame(index: int) -> void:
	if _frames.is_empty():
		_finish()
		return
	_index = clampi(index, 0, _frames.size() - 1)
	var frame: Dictionary = _frames[_index]
	_round_label.text = HudCampStoryVocab.REPLAY_ROUND_FORMAT % int(frame["round"])
	_log_label.text = HudCampStoryVocab.frame_log(frame)
	_you_figures.set_counts(int(frame["you_standing"]), int(frame["you_start"]))
	_them_figures.set_counts(int(frame["them_standing"]), int(frame["them_start"]))
	var you_pct := HudCampStoryVocab.holding_percent(int(frame["you_standing"]), int(frame["you_start"]))
	var them_pct := HudCampStoryVocab.holding_percent(int(frame["them_standing"]), int(frame["them_start"]))
	_you_hold.share = float(you_pct) / HudCampStoryVocab.GATES_STATUS_PERCENT
	_them_hold.share = float(them_pct) / HudCampStoryVocab.GATES_STATUS_PERCENT
	_you_hold.queue_redraw()
	_them_hold.queue_redraw()
	_you_hold_label.text = HudCampStoryVocab.REPLAY_HOLDING_FORMAT % you_pct
	_them_hold_label.text = HudCampStoryVocab.REPLAY_HOLDING_FORMAT % them_pct

## One figure per fighter (capped), the fallen drawn dim after the standing.
class FigureRow extends Control:
	var ink := Color.WHITE
	var right_aligned := false
	var standing := 0
	var start := 0

	func set_counts(now: int, full: int) -> void:
		standing = now
		start = full
		queue_redraw()

	func _draw() -> void:
		if start <= 0:
			return
		var shown := mini(start, HudCampStoryVocab.REPLAY_FIGURE_CAP)
		var alive := roundi(float(shown) * float(standing) / float(start))
		var fig := HudCampStoryVocab.REPLAY_FIGURE_SIZE
		var step := fig.x + HudCampStoryVocab.REPLAY_FIGURE_GAP
		var per_row := maxi(int(size.x / step), 1)
		for i in range(shown):
			var column := i % per_row
			var line := i / per_row
			var x := float(column) * step
			if right_aligned:
				x = size.x - fig.x - float(column) * step
			var origin := Vector2(x, float(line) * (fig.y + HudCampStoryVocab.REPLAY_FIGURE_GAP))
			var tint := ink if i < alive else ink.darkened(HudCampStoryVocab.REPLAY_FALLEN_DARKEN)
			if i >= alive:
				tint.a = HudCampStoryVocab.BATTLEFIELD_MARK_ALPHA
			draw_circle(origin + Vector2(fig.x * 0.5, fig.x * 0.3), fig.x * 0.25, tint)
			draw_rect(Rect2(origin + Vector2(fig.x * 0.2, fig.x * 0.65), Vector2(fig.x * 0.6, fig.y - fig.x * 0.65)), tint)

## A rounded track with the holding share filled from the near edge.
class HoldBar extends Control:
	var ink := Color.WHITE
	var right_aligned := false
	var share := 1.0

	func _draw() -> void:
		var track := StyleBoxFlat.new()
		track.bg_color = HudStyle.LINE_SOFT
		track.set_corner_radius_all(HudCampStoryVocab.BAR_RADIUS)
		draw_style_box(track, Rect2(Vector2.ZERO, size))
		var width := clampf(share, HudCampStoryVocab.REPLAY_HOLD_BAR_MIN_SHARE, 1.0) * size.x
		if width <= 0.0:
			return
		var fill := StyleBoxFlat.new()
		fill.bg_color = ink
		fill.set_corner_radius_all(HudCampStoryVocab.BAR_RADIUS)
		var x := size.x - width if right_aligned else 0.0
		draw_style_box(fill, Rect2(x, 0.0, width, size.y))
