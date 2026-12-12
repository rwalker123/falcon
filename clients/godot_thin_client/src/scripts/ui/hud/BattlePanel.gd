extends BattleCard
class_name BattlePanel

## **THE BATTLE PANEL** (`docs/plan_battles.md`, "The battle panel lists the formation, not the TOE"):
## the brawl at one camp. A header names the attacker, one row per group holding a position, and ONE
## summary line. It renders the sim's `BattleState` and derives nothing but the two loss totals.
##
## **A ROW IS GRAPHICS, NOT WORDS.** Who (Army / Militia / the pack), where (Front), a strength bar
## split standing / wounded / dead with a tick where the group breaks, a broken mark and a pursue
## mark (both icons with hover tooltips), and the group's one order for the next turn. Counts live in
## the bar's tooltip; stances and weapons live behind the side's TOE link, never as rows here.
##
## **A SETTLED BATTLE HIDES ITS ORDERS** and shows its outcome in the header instead; the controller
## holds the last state because the server sends the result for one frame only.

signal order_requested(group: String, order: String)
signal pursue_requested(group: String, on: bool)
signal front_requested(group: String, front: String)
## The empty militia row's link: open the Home guard of this camp, where the militia call is set.
signal home_guard_requested(band_id: int)

const PAYLOAD_BATTLE := "battle"
## The viewer's side of the battle, resolved by the controller: the camp's name, whether the camp is the
## viewer's own, and the viewer's own units (`{unit id: name}`) so a unit group is told mine from theirs.
const PAYLOAD_CAMP_NAME := "camp_name"
const PAYLOAD_CAMP_MINE := "camp_mine"
const PAYLOAD_MY_UNITS := "my_units"
## The Home guard's militia setting word ("none" / "half" / "all") and the camp's band id, for the verdict's WHY
## line and the empty militia row's link.
const PAYLOAD_MILITIA_CALL := "militia_call"
const PAYLOAD_CAMP_ID := "camp_id"

var _payload: Dictionary = {}
var _camp_mine := true
var _my_units: Dictionary = {}
var _attacker_name := ""
var _attacker_unit := 0
var _field := false
var _camp_name := ""
var _militia_call := HudBattleVocab.MILITIA_CALL_NONE
var _camp_id := 0

func _ready() -> void:
	configure("BattlePanel", HudBattleVocab.BATTLE_TITLE, HudBattleVocab.BATTLE_WIDTH,
		HudBattleVocab.BATTLE_PLACEMENT_X)

func render(payload: Dictionary) -> void:
	_payload = payload
	var battle: Dictionary = payload.get(PAYLOAD_BATTLE, {})
	_camp_mine = bool(payload.get(PAYLOAD_CAMP_MINE, true))
	_my_units = payload.get(PAYLOAD_MY_UNITS, {})
	_militia_call = String(payload.get(PAYLOAD_MILITIA_CALL, HudBattleVocab.MILITIA_CALL_NONE))
	_camp_id = int(payload.get(PAYLOAD_CAMP_ID, 0))
	_attacker_name = String(battle.get(HudBattleVocab.BATTLE_ATTACKER_NAME_KEY, ""))
	_attacker_unit = int(battle.get(HudBattleVocab.BATTLE_ATTACKER_UNIT_KEY, 0))
	_field = String(battle.get(HudBattleVocab.BATTLE_SITE_KEY, "")) == HudBattleVocab.SITE_FIELD
	_camp_name = String(payload.get(PAYLOAD_CAMP_NAME, ""))
	set_title(_title_for(battle, String(payload.get(PAYLOAD_CAMP_NAME, ""))))
	var groups: Array = battle.get(HudBattleVocab.BATTLE_GROUPS_KEY, [])
	var outcome := String(battle.get(HudBattleVocab.BATTLE_OUTCOME_KEY, HudBattleVocab.OUTCOME_ONGOING))
	var body := fresh_body()
	body.add_child(_build_header(battle, groups, outcome))
	var rows := VBoxContainer.new()
	rows.name = "BattleRows"
	rows.add_theme_constant_override("separation", HudBattleVocab.BATTLE_ROW_SEPARATION)
	for group_variant in groups:
		var group: Dictionary = group_variant
		var live := outcome == HudBattleVocab.OUTCOME_ONGOING
		var block := VBoxContainer.new()
		block.name = "Group_" + HudBattleVocab.group_key(group)
		block.add_theme_constant_override("separation", HudBattleVocab.BATTLE_DETAIL_SEPARATION)
		block.add_child(_build_row(group, live))
		block.add_child(_build_detail_row(group, live))
		rows.add_child(block)
	if _camp_mine and not _field and not _has_group(groups, HudBattleVocab.GROUP_MILITIA):
		rows.add_child(_build_stayed_home_row())
	body.add_child(rows)
	body.add_child(_build_summary(battle, groups))
	present()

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
	word.text = HudCampStoryVocab.MILITIA_STAYED_HOME_FORMAT % String(
		HudCampStoryVocab.MILITIA_CALL_WORDS.get(_militia_call, _militia_call.capitalize()))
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
	link.pressed.connect(func() -> void: home_guard_requested.emit(_camp_id))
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

func _build_header(battle: Dictionary, groups: Array, outcome: String) -> Control:
	var box := VBoxContainer.new()
	box.name = "BattleHeader"
	var attacker := String(battle.get(HudBattleVocab.BATTLE_ATTACKER_KEY, "")).capitalize()
	if _attacker_name != "":
		attacker = _attacker_name
	var count := 0.0
	var strength := 0.0
	for group_variant in groups:
		var group: Dictionary = group_variant
		var attacking_kind := String(group.get(HudBattleVocab.GROUP_KIND_KEY, ""))
		if attacking_kind != HudBattleVocab.GROUP_PACK and attacking_kind != HudBattleVocab.GROUP_UNIT:
			continue
		count += float(group.get(HudBattleVocab.GROUP_START_KEY, 0.0))
		for block in group.get("contingents", []):
			strength += float((block as Dictionary).get("standing", 0.0)) \
				* float((block as Dictionary).get("attack", 0.0))
	var line := Label.new()
	line.name = "AttackerLine"
	line.text = HudBattleVocab.BATTLE_HEADER_FORMAT % [attacker, roundi(count),
		String.num(strength, HudBattleVocab.BATTLE_STRENGTH_DECIMALS)]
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
	if outcome != HudBattleVocab.OUTCOME_ONGOING:
		var result := Label.new()
		result.name = "OutcomeLine"
		var verdict := HudCampStoryVocab.verdict(battle, "" if _field else _camp_name, _camp_mine, _militia_call,
			_my_units)
		result.text = String(verdict["head"])
		result.add_theme_font_size_override("font_size", HudBattleVocab.CARD_TITLE_FONT_SIZE)
		result.add_theme_color_override("font_color", verdict["color"] as Color)
		box.add_child(result)
		var why := Label.new()
		why.name = "VerdictWhy"
		why.text = String(verdict["why"])
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		why.custom_minimum_size = Vector2(HudBattleVocab.BATTLE_WIDTH - HudBattleVocab.BATTLE_ROW_LABEL_WIDTH, 0.0)
		why.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
		why.add_theme_color_override("font_color", HudStyle.INK_DIM)
		box.add_child(why)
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

	if live and ours and _orders_for(group).size() > 0:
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
	if live and _mine(group) and _orders_for(group).size() > 0:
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
	if not _mine(group):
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

# ---- summary ----------------------------------------------------------------

## ONE line: rounds fought and the killed on each side. Whole bodies, summed off the groups the sim sent.
func _build_summary(battle: Dictionary, groups: Array) -> Control:
	var ours := 0.0
	var theirs := 0.0
	for group_variant in groups:
		var group: Dictionary = group_variant
		var killed := float(group.get(HudBattleVocab.GROUP_KILLED_KEY, 0.0))
		if _mine(group):
			ours += killed
		else:
			theirs += killed
	var rounds := int(battle.get(HudBattleVocab.BATTLE_ROUNDS_KEY, 0))
	var label := Label.new()
	label.name = "SummaryLine"
	label.text = (HudBattleVocab.BATTLE_SUMMARY_ONE_ROUND % [roundi(ours), roundi(theirs)]) if rounds == 1 \
		else (HudBattleVocab.BATTLE_SUMMARY_FORMAT % [rounds, roundi(ours), roundi(theirs)])
	label.add_theme_font_size_override("font_size", HudBattleVocab.CARD_SMALL_FONT_SIZE)
	label.add_theme_color_override("font_color", HudStyle.INK_DIM)
	return label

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
