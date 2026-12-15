extends BattleCard
class_name BattlePanel

## **THE ONE BATTLE PANEL** (`docs/plan_battles.md`, `.claude/rules/client/hud-modules.md` -> "One battle panel"): the
## whole of one fight in one stage question. TOP: the replay of this turn's rounds (two sides of figures dropping, a
## holding bar each, one log line a round) and, when it has played, the verdict. UNDER IT: what the battle cost, one line
## a side, dead and wounded apart. LAST, and only while the fight is unsettled: one row per group holding a position, with
## its order buttons.
##
## **THE COUNTS ARE `HudCampStoryVocab`'s, ONE SET.** The cost lines read `losses`, the replay's per-round log reads
## the deltas of the same ledgers (`replay_frames`), so the rounds sum to the cost and neither is a second opinion.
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

signal order_requested(group: String, order: String)
signal pursue_requested(group: String, on: bool)
signal front_requested(group: String, front: String)
## The empty militia row's link: open this camp's band, where the militia is set.
signal militia_setting_requested(band_id: int)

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
## Whether this state of the battle has not been replayed yet, the key naming the state (`<id>:<rounds>`), the tally before
## this turn's first round (a battle begun in an earlier turn) and the camp's morale `{before, after}` when it moved.
const PAYLOAD_REPLAY := "replay"
const PAYLOAD_REPLAY_KEY := "replay_key"
const PAYLOAD_PRIOR := "prior"
## An ONLOOKER's battle (neither side the viewer's): the panel has no controls, and each side is named by its people.
## `PAYLOAD_CAMP_MINE` then says whether the battle is at a camp (the camp's side is the "you" slot of the one count) and
## `PAYLOAD_MY_UNITS` holds the unit ids of that slot's side.
const PAYLOAD_ONLOOKER := "onlooker"
const PAYLOAD_PEOPLE_CAMP := "people_camp"
const PAYLOAD_PEOPLE_ATTACKER := "people_attacker"
const PAYLOAD_MORALE := "morale"
const MORALE_BEFORE_KEY := "before"
const MORALE_AFTER_KEY := "after"

var _payload: Dictionary = {}
var _camp_mine := true
var _onlooker := false
var _people_camp := ""
var _people_attacker := ""
var _my_units: Dictionary = {}
var _attacker_name := ""
var _attacker_unit := 0
var _field := false
var _camp_name := ""
var _militia := 0
var _camp_id := 0
var _frames: Array = []
var _anim_key := ""
var _anim_index := -1
var _anim_done := true
var _clock := 0.0
var _round_label: Label = null
var _log_label: Label = null
var _you_figures: FigureRow = null
var _them_figures: FigureRow = null
var _you_hold: HoldBar = null
var _them_hold: HoldBar = null
var _you_hold_label: Label = null
var _them_hold_label: Label = null
var _after_box: VBoxContainer = null
var _skip_hint: Label = null

func _ready() -> void:
	configure("BattlePanel", HudBattleVocab.BATTLE_TITLE, HudBattleVocab.BATTLE_WIDTH,
		HudBattleVocab.BATTLE_PLACEMENT_X)
	set_process(false)

func _process(delta: float) -> void:
	# A replay waiting behind another question (hidden in the stage) does not play out unseen.
	if _anim_done or not is_visible_in_tree():
		return
	_clock += delta
	if _clock >= HudCampStoryVocab.REPLAY_ROUND_SECONDS:
		_clock = 0.0
		_step_replay()

func is_replay_done() -> bool:
	return _anim_done

func replay_frame_index() -> int:
	return _anim_index

func replay_frames() -> Array:
	return _frames

func render(payload: Dictionary) -> void:
	_payload = payload
	var battle: Dictionary = payload.get(PAYLOAD_BATTLE, {})
	_camp_mine = bool(payload.get(PAYLOAD_CAMP_MINE, true))
	_my_units = payload.get(PAYLOAD_MY_UNITS, {})
	_militia = int(payload.get(PAYLOAD_MILITIA, 0))
	_camp_id = int(payload.get(PAYLOAD_CAMP_ID, 0))
	_attacker_name = String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	_attacker_unit = int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	_field = String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD
	_camp_name = String(payload.get(PAYLOAD_CAMP_NAME, ""))
	_onlooker = bool(payload.get(PAYLOAD_ONLOOKER, false))
	_people_camp = String(payload.get(PAYLOAD_PEOPLE_CAMP, ""))
	_people_attacker = String(payload.get(PAYLOAD_PEOPLE_ATTACKER, ""))
	set_title(HudCampStoryVocab.ONLOOKER_TITLE_FORMAT % [_people_camp, _people_attacker] if _onlooker \
		else _title_for(battle, String(payload.get(PAYLOAD_CAMP_NAME, ""))))
	var groups: Array = battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, [])
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	var live := outcome == HudBattleVocab.OUTCOME_ONGOING
	_frames = HudCampStoryVocab.replay_frames(battle, _camp_mine, _my_units, payload.get(PAYLOAD_PRIOR, {}))
	_settle_replay_state(String(payload.get(PAYLOAD_REPLAY_KEY, "")), bool(payload.get(PAYLOAD_REPLAY, false)))
	var body := fresh_body()
	body.add_child(_build_header(battle, groups))
	body.add_child(_build_replay(battle))
	_after_box = VBoxContainer.new()
	_after_box.name = "AfterReplay"
	_after_box.add_theme_constant_override("separation", HudBattleVocab.CARD_SECTION_SEPARATION)
	_after_box.visible = _anim_done
	body.add_child(_after_box)
	_after_box.add_child(_build_verdict(battle, live))
	_after_box.add_child(_build_cost(battle, payload.get(PAYLOAD_MORALE, {})))
	if live:
		var rows := VBoxContainer.new()
		rows.name = "BattleRows"
		rows.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)
		for group_variant in groups:
			var group: Dictionary = group_variant
			var block := VBoxContainer.new()
			block.name = "Group_" + HudBattleVocab.group_key(group)
			block.add_theme_constant_override("separation", HudBattleVocab.BATTLE_DETAIL_SEPARATION)
			block.add_child(_build_row(group, live))
			block.add_child(_build_detail_row(group, live))
			rows.add_child(block)
		if _camp_mine and not _onlooker and not _field and not _has_group(groups, HudBattleVocab.GROUP_MILITIA):
			rows.add_child(_build_stayed_home_row())
		_after_box.add_child(rows)
	_show_frame(_anim_index)
	set_process(not _anim_done)
	present()

# ---- the replay -------------------------------------------------------------------------------

## Decide where the replay stands for this render: the same key resumes; a new key starts a replay when asked to (and
## there are rounds to play), else shows the end state directly -- which is what a reopen is.
func _settle_replay_state(key: String, replay: bool) -> void:
	if key != "" and key == _anim_key:
		_anim_index = clampi(_anim_index, 0, maxi(_frames.size() - 1, 0))
		return
	_anim_key = key
	_clock = 0.0
	var plays := replay and _frames.size() > 0
	_anim_index = 0 if plays else maxi(_frames.size() - 1, 0)
	_anim_done = not plays

func _build_replay(battle: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.name = "Replay"
	box.mouse_filter = Control.MOUSE_FILTER_STOP
	box.add_theme_constant_override("separation", HudCampStoryVocab.CARD_SEPARATION)
	box.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			skip_replay())
	var sides := HBoxContainer.new()
	sides.add_theme_constant_override("separation", HudCampStoryVocab.CARD_PADDING)
	box.add_child(sides)
	var you_name := _camp_name if _camp_mine and _camp_name != "" else HudCampStoryVocab.REPLAY_YOU_FALLBACK
	var them_name := _attacker_name if _camp_mine and _attacker_name != "" else HudCampStoryVocab.REPLAY_THEM_FALLBACK
	if _onlooker:
		you_name = _people_camp
		them_name = _people_attacker
	sides.add_child(_build_side(you_name, true))
	_round_label = _plain_label(HudCampStoryVocab.REPLAY_VS, HudCampStoryVocab.REPLAY_ROUND_FONT_SIZE, HudStyle.WARN, "Round")
	_round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_round_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sides.add_child(_round_label)
	sides.add_child(_build_side(them_name, false))
	_log_label = _plain_label("", HudCampStoryVocab.BODY_FONT_SIZE, HudStyle.INK_DIM, "Log")
	_log_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log_label.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.REPLAY_FIGURE_SIZE.y)
	box.add_child(_log_label)
	_skip_hint = _plain_label(HudCampStoryVocab.REPLAY_SKIP_HINT, HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_FAINT,
		"SkipHint")
	_skip_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_skip_hint.visible = not _anim_done
	box.add_child(_skip_hint)
	return box

func _plain_label(text: String, font_size: int, ink: Color, node_name: String, wrap: bool = false) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _build_side(side_name: String, yours: bool) -> Control:
	var column := VBoxContainer.new()
	column.name = "You" if yours else "Them"
	column.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_SIDE_WIDTH, 0.0)
	var ink := HudStyle.VOICE_INK if yours else HudStyle.DANGER
	var name_label := _plain_label(side_name, HudCampStoryVocab.REPLAY_NAME_FONT_SIZE, ink, "SideName")
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if yours else HORIZONTAL_ALIGNMENT_RIGHT
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(name_label)
	var figures := FigureRow.new()
	figures.name = "Figures"
	figures.ink = ink
	figures.right_aligned = not yours
	figures.mouse_filter = Control.MOUSE_FILTER_IGNORE
	figures.custom_minimum_size = Vector2(HudCampStoryVocab.REPLAY_SIDE_WIDTH,
		HudCampStoryVocab.REPLAY_FIGURE_SIZE.y * 2.0 + HudCampStoryVocab.REPLAY_FIGURE_GAP)
	column.add_child(figures)
	var hold := HoldBar.new()
	hold.name = "Hold"
	hold.ink = ink
	hold.right_aligned = not yours
	hold.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hold.custom_minimum_size = Vector2(0.0, HudCampStoryVocab.REPLAY_HOLD_BAR_HEIGHT)
	column.add_child(hold)
	var hold_label := _plain_label("", HudCampStoryVocab.SMALL_FONT_SIZE, HudStyle.INK_DIM, "HoldLabel")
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

func _step_replay() -> void:
	if _anim_index + 1 < _frames.size():
		_show_frame(_anim_index + 1)
	else:
		_finish_replay()

## Jump to the last round and the verdict (a click on the replay).
func skip_replay() -> void:
	if _anim_done:
		return
	_show_frame(_frames.size() - 1)
	_finish_replay()

func _finish_replay() -> void:
	if _anim_done:
		return
	_anim_done = true
	set_process(false)
	if _after_box != null:
		_after_box.visible = true
	if _skip_hint != null:
		_skip_hint.visible = false
	refit()

## Show round `index` of the replay (0-based): the figures, the holding bars and the log line.
func _show_frame(index: int) -> void:
	if _frames.is_empty() or _round_label == null:
		return
	_anim_index = clampi(index, 0, _frames.size() - 1)
	var frame: Dictionary = _frames[_anim_index]
	_round_label.text = HudCampStoryVocab.REPLAY_ROUND_FORMAT % int(frame["round"])
	_log_label.text = HudCampStoryVocab.frame_log(frame, _side_format(true), _side_format(false))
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

## Harness hook: show round `index` without the clock.
func show_frame(index: int) -> void:
	_show_frame(index)

# ---- the verdict and the cost -------------------------------------------------------------------

## The verdict, which says who holds the camp (and so is not repeated anywhere else), and ONE line on why.
func _build_verdict(battle: Dictionary, live: bool) -> Control:
	var box := VBoxContainer.new()
	box.name = "Verdict"
	var verdict := HudCampStoryVocab.onlooker_verdict(battle, "" if _field else _camp_name, _people_camp,
		_people_attacker, _my_units) if _onlooker \
		else HudCampStoryVocab.verdict(battle, "" if _field else _camp_name, _camp_mine, _militia, _my_units)
	var head := _plain_label(String(verdict["head"]), HudCampStoryVocab.REPLAY_VERDICT_FONT_SIZE,
		verdict["color"] as Color, "OngoingLine" if live else "OutcomeLine")
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(head)
	var why := _plain_label(String(verdict["why"]), HudBattleVocab.CARD_SMALL_FONT_SIZE, HudStyle.INK_DIM, "VerdictWhy", true)
	why.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	why.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_WIDTH - HudBattleVocab.BATTLE_ROW_LABEL_WIDTH, 0.0)
	box.add_child(why)
	return box

## What the battle cost, so far: one line a side, from the one count (`HudCampStoryVocab.losses`); a morale line only when
## morale moved.
func _build_cost(battle: Dictionary, morale: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.name = "Cost"
	var tally := HudCampStoryVocab.losses(battle, _camp_mine, _my_units)
	var yours := _plain_label(HudCampStoryVocab.cost_line(_side_format(true),
		int(tally[HudCampStoryVocab.LOSS_YOURS_DEAD]), int(tally[HudCampStoryVocab.LOSS_YOURS_WOUNDED])),
		HudBattleVocab.CARD_ROW_FONT_SIZE, HudStyle.VOICE_INK, "CostYours")
	var theirs := _plain_label(HudCampStoryVocab.cost_line(_side_format(false),
		int(tally[HudCampStoryVocab.LOSS_THEIRS_DEAD]), int(tally[HudCampStoryVocab.LOSS_THEIRS_WOUNDED])),
		HudBattleVocab.CARD_ROW_FONT_SIZE, HudStyle.DANGER, "CostTheirs")
	box.add_child(yours)
	box.add_child(theirs)
	if morale is Dictionary and not (morale as Dictionary).is_empty():
		box.add_child(_plain_label(HudCampStoryVocab.COST_MORALE_FORMAT % [
			roundi(float(morale[MORALE_BEFORE_KEY]) * HudCampStoryVocab.GATES_STATUS_PERCENT),
			roundi(float(morale[MORALE_AFTER_KEY]) * HudCampStoryVocab.GATES_STATUS_PERCENT)],
			HudBattleVocab.CARD_SMALL_FONT_SIZE, HudStyle.INK_DIM, "CostMorale"))
	return box

## The format of one side's cost line and log entry: "Yours: %s" / "Theirs: %s", or the people's name for an onlooker.
func _side_format(yours: bool) -> String:
	if _onlooker:
		return HudCampStoryVocab.people_format(_people_camp if yours else _people_attacker)
	return HudCampStoryVocab.COST_YOURS_FORMAT if yours else HudCampStoryVocab.COST_THEIRS_FORMAT

## Whether the viewer may order this group: an onlooker never can, whatever side the group is on.
func _controls(group: Dictionary) -> bool:
	return not _onlooker and _mine(group)

func _has_group(groups: Array, kind: String) -> bool:
	for group in groups:
		if String((group as Dictionary).get(HudBattleVocab.GROUP_KIND_KEY, "")) == kind:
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

## A unit marching on a camp is titled by the camp it fights at; a pack at the viewer's camp keeps the
## panel's plain title.
func _title_for(battle: Dictionary, camp_name: String) -> String:
	if _field:
		return HudBattleVocab.BATTLE_FIELD_TITLE
	var unit_attack := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KIND_KEY, "")) \
		== HudBattleVocab.ATTACKER_KIND_UNIT
	if unit_attack and camp_name != "":
		return HudBattleVocab.BATTLE_TITLE_FORMAT % camp_name.to_upper()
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

# ---- header -----------------------------------------------------------------

func _build_header(battle: Dictionary, groups: Array) -> Control:
	var box := VBoxContainer.new()
	box.name = "BattleHeader"
	var attacker := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KEY, "")).capitalize()
	if _attacker_name != "":
		attacker = _attacker_name
	var count := 0.0
	for group_variant in groups:
		var group: Dictionary = group_variant
		var attacking_kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
		if attacking_kind != HudBattleVocab.GROUP_PACK and attacking_kind != HudBattleVocab.GROUP_UNIT:
			continue
		count += float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0))
	var line := Label.new()
	line.name = "AttackerLine"
	line.text = HudBattleVocab.BATTLE_HEADER_FORMAT % [attacker, roundi(count)]
	line.add_theme_font_size_override("font_size", HudBattleVocab.CARD_ROW_FONT_SIZE)
	line.add_theme_color_override("font_color", HudStyle.INK)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", HudBattleVocab.BATTLE_HEADER_SEPARATION)
	top.add_child(line)
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_DEFENCE_KEY, false)):
		top.add_child(_surprise_tag("SurprisedTag", HudBattleVocab.BATTLE_TAG_SURPRISED,
			HudBattleVocab.BATTLE_TAG_SURPRISED_TOOLTIP))
	if bool(battle.get(HudBattleVocab.BATTLE_SURPRISED_ATTACK_KEY, false)):
		top.add_child(_surprise_tag("CaughtUnreadyTag", HudBattleVocab.BATTLE_TAG_CAUGHT_UNREADY,
			HudBattleVocab.BATTLE_TAG_CAUGHT_UNREADY_TOOLTIP))
	box.add_child(top)
	return box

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
	who.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_ROW_LABEL_WIDTH, 0.0)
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
	skill.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_ROW_LABEL_WIDTH + HudBattleVocab.BATTLE_WHERE_WIDTH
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
	bar.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_BAR_MIN_WIDTH, HudBattleVocab.BATTLE_BAR_HEIGHT)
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
				tint.a = HudCampStoryVocab.REPLAY_FALLEN_ALPHA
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
