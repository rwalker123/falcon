class_name MilitiaCard
extends RefCounted

## **THE BAND'S MILITIA CARD** (`docs/plan_battles.md`, "Governments raise soldiers"). A band has no soldiers, only
## its militia: a count of workers who answer the call when the camp is attacked. All-`static`, stateless: the card is
## built from the band's cohort row and every act it offers is a Callable the caller handed in, so this file reads
## state and emits nothing.
##
## The card is a title row (`Militia` and an ⓘ holding the description), a stepper whose number is the setting ALONE (and can
## be typed), a bar under it -- who can answer, then an amber hatched share who cannot -- the fight chip while the battle is held,
## the amber `⚠ N short of weapons` alert (pressing it opens the militia's equipment grid), one line saying what its tribe or
## city levies from the band, and -- for a band in no tribe -- `War party…`, which sends some of the militia out on a raid.

const POPOVER_NAME := "MilitiaEquipment"
const WAR_PARTY_POPOVER_NAME := "WarPartyForm"

static func militia_of(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.MILITIA_KEY, 0))

## The most a war party can take: the militia, held to the workers the band can spare (the cohort's own number).
static func war_party_cap(band: Dictionary) -> int:
	return mini(militia_of(band), int(band.get(HudBattleVocab.WAR_PARTY_MAX_KEY, 0)))

static func working_age_of(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.WORKING_AGE_KEY, 0))

static func short_of(band: Dictionary) -> int:
	return roundi(float(band.get(HudBattleVocab.MILITIA_SHORT_KEY, 0.0)))

# ---- The last fight: its loss line, the shortfall and their words (#975) --------------------------------------------

static func has_last_battle(band: Dictionary) -> bool:
	return bool(band.get(HudBattleVocab.HAS_LAST_BATTLE_KEY, false))

static func last_battle_id(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_ID_KEY, 0))

static func last_battle_turn(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_TURN_KEY, 0))

## The camp side's whole count of dead (the battle panel's "yours" cost line), and of wounded.
static func last_battle_killed(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_KILLED_KEY, 0))

static func last_battle_militia_killed(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_MILITIA_KILLED_KEY, 0))

static func last_battle_militia_wounded(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_MILITIA_WOUNDED_KEY, 0))

static func last_battle_heal_turn(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.LAST_BATTLE_HEAL_TURN_KEY, 0))

static func can_answer_of(band: Dictionary) -> int:
	return int(band.get(HudBattleVocab.MILITIA_CAN_ANSWER_KEY, 0))

## Whether fewer of the militia can answer than the card's setting.
static func is_short_to_answer(band: Dictionary) -> bool:
	return can_answer_of(band) < militia_of(band)

## The militia's own loss in the last fight in words, zero parts dropped: `12 dead, 8 wounded`, `""` when nobody was lost.
static func fight_loss_words(band: Dictionary) -> String:
	return HudCampStoryVocab.loss_words(last_battle_militia_killed(band), last_battle_militia_wounded(band))

## The fight chip's parts, in order, zero parts dropped, each `{text, ink}`: the turn stamp (`T5`), the dead (`12 dead`), the
## wounded (`8 wounded`, amber).
static func fight_chip_parts(band: Dictionary) -> Array:
	var parts: Array = [{"text": HudBattleVocab.turn_stamp(last_battle_turn(band)), "ink": HudStyle.INK_DIM}]
	var killed := last_battle_militia_killed(band)
	if killed > 0:
		parts.append({"text": HudCampStoryVocab.LOSS_DEAD_FORMAT % killed, "ink": HudStyle.INK})
	var wounded := last_battle_militia_wounded(band)
	if wounded > 0:
		parts.append({"text": HudCampStoryVocab.LOSS_WOUNDED_FORMAT % wounded, "ink": HudStyle.WARN})
	return parts

## The chip's whole sentence: `Fight at the gates, turn 5: 12 dead, 8 wounded (back in 3 turns). Open the battle.`
static func fight_chip_tooltip(band: Dictionary, current_turn: int) -> String:
	var words := fight_loss_words(band)
	var back := ""
	if last_battle_militia_wounded(band) > 0:
		var turns := last_battle_heal_turn(band) - current_turn
		if turns > 1:
			back = HudBattleVocab.FIGHT_CHIP_BACK_FORMAT % turns
		elif turns == 1:
			back = HudBattleVocab.FIGHT_CHIP_BACK_ONE
	var losses := (HudBattleVocab.FIGHT_CHIP_TIP_LOSSES_FORMAT % [words, back]) if words != "" else ""
	return HudBattleVocab.FIGHT_CHIP_TIP_FORMAT % [last_battle_turn(band), losses]

## The ⓘ's tooltip: the card's description, and -- from the turn after a fight (`chip_shown` false) -- `Last fight (T5): 12 dead,
## 8 wounded.` (militia figures, zero parts dropped; nothing when nobody was lost).
static func info_tooltip(band: Dictionary, chip_shown: bool) -> String:
	var tip := HudBattleVocab.MILITIA_CARD_HINT
	var words := fight_loss_words(band)
	if has_last_battle(band) and not chip_shown and words != "":
		tip += HudBattleVocab.MILITIA_LAST_FIGHT_FORMAT % [HudBattleVocab.turn_stamp(last_battle_turn(band)), words]
	return tip

## The answer bar's shares of the setting: `[can answer, cannot]`, each 0..1 (both 0 for a setting of nothing).
static func answer_shares(band: Dictionary) -> Array:
	var set := militia_of(band)
	if set <= 0:
		return [0.0, 0.0]
	var ready := clampi(can_answer_of(band), 0, set)
	return [float(ready) / float(set), float(set - ready) / float(set)]

## The bar's tooltip: why fewer can answer (`shortfall_tooltip`), or `All 70 can answer.`
static func answer_tooltip(band: Dictionary, away_on_parties: int, warriors: int) -> String:
	if is_short_to_answer(band):
		return shortfall_tooltip(band, away_on_parties, warriors)
	return HudBattleVocab.MILITIA_ALL_ANSWER_FORMAT % militia_of(band) if militia_of(band) > 0 else ""

## Why fewer can answer, from what is on the wire (`warriors` is the Warrior row, read by the caller); only the causes that are not 0 are named.
static func shortfall_tooltip(band: Dictionary, away_on_parties: int, warriors: int) -> String:
	var causes: Array = []
	var wounded := int(band.get(HudWorkVocab.BAND_WOUNDED_KEY, 0))
	var unfit := int(band.get(HudWorkVocab.BAND_UNFIT_KEY, 0))
	if wounded > 0:
		causes.append(HudBattleVocab.SHORTFALL_CAUSE_WOUNDED_FORMAT % wounded)
	if unfit > 0:
		causes.append(HudBattleVocab.SHORTFALL_CAUSE_UNFIT_FORMAT % unfit)
	if away_on_parties > 0:
		causes.append(HudBattleVocab.SHORTFALL_CAUSE_AWAY_FORMAT % away_on_parties)
	if warriors > 0:
		causes.append(HudBattleVocab.SHORTFALL_CAUSE_WARRIORS_FORMAT % warriors)
	var why := HudBattleVocab.SHORTFALL_CAUSE_SEPARATOR.join(causes) if not causes.is_empty() \
		else HudBattleVocab.SHORTFALL_TOOLTIP_FALLBACK
	return HudBattleVocab.SHORTFALL_TOOLTIP_FORMAT % why

## `3 of Rushford's people serve as soldiers, levied by Kestrel Tribe.`, or `""` for a band nobody levies from.
static func levied_text(band: Dictionary) -> String:
	var levied := int(band.get(HudBattleVocab.LEVIED_SOLDIERS_KEY, 0))
	if levied <= 0:
		return ""
	var government := String(band.get(HudBattleVocab.LEVY_GOVERNMENT_KEY, ""))
	var who := String(band.get(HudTribeVocab.KEY_CITY_NAME, "")) if government == HudArmyVocab.GUARD_GOVERNMENT_CITY \
		else String(band.get("tribe_name", ""))
	if who == "":
		who = HudBattleVocab.MILITIA_LEVY_UNNAMED
	var band_name := HudFormat.band_name(band)
	return (HudBattleVocab.MILITIA_LEVIED_ONE_FORMAT % [band_name, who]) if levied == 1 \
		else HudBattleVocab.MILITIA_LEVIED_FORMAT % [levied, band_name, who]

## The militia's weapon grid: one row per (stance, weapon) of the cohort's `militia_toe`, a bare-handed row in amber.
static func build_toe_grid(rows: Array, item_names: Dictionary) -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "MilitiaGrid"
	grid.columns = HudBattleVocab.TOE_HEADERS.size()
	grid.add_theme_constant_override("h_separation", HudBattleVocab.TOE_COLUMN_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudBattleVocab.TOE_ROW_SEPARATION)
	for header in HudBattleVocab.TOE_HEADERS:
		grid.add_child(_label(String(header), HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	for row_variant in rows:
		var row: Dictionary = row_variant
		var item := String(row.get(HudBattleVocab.TOE_ROW_ITEM_KEY, ""))
		var bare := item == ""
		var stance := String(row.get(HudBattleVocab.TOE_ROW_STANCE_KEY, ""))
		var item_text := String(item_names.get(item, item.replace("_", " ").capitalize()))
		grid.add_child(_label(HudBattleVocab.TOE_BARE_HANDS if bare else item_text,
			HudStyle.WARN if bare else HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_label(String(HudBattleVocab.TOE_STANCE_LABELS.get(stance, stance)),
			HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_label(str(roundi(float(row.get(HudBattleVocab.TOE_ROW_COUNT_KEY, 0.0)))),
			HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		for stat_key in [HudBattleVocab.TOE_ROW_ATTACK_KEY, HudBattleVocab.TOE_ROW_DEFENSE_KEY]:
			grid.add_child(_label(String.num(float(row.get(stat_key, 0.0)), HudBattleVocab.TOE_STAT_DECIMALS),
				HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	return grid

static func _label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

## The equipment popover: the militia's grid, or what to say when nobody is armed. Parented to `host`.
static func open_equipment(host: Node, band: Dictionary, item_names: Dictionary) -> PopupPanel:
	var popup := PopupPanel.new()
	popup.name = POPOVER_NAME
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(HudBattleVocab.MILITIA_POPOVER_WIDTH, 0.0)
	column.add_theme_constant_override("separation", HudBattleVocab.TOE_ROW_SEPARATION * 2)
	column.add_child(_label(HudBattleVocab.MILITIA_EQUIPMENT_TITLE, HudStyle.INK_FAINT,
		HudBattleVocab.CARD_SMALL_FONT_SIZE))
	var rows: Array = band.get(HudBattleVocab.MILITIA_TOE_KEY, [])
	if rows.is_empty():
		column.add_child(_label(HudBattleVocab.TOE_EMPTY, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	else:
		column.add_child(build_toe_grid(rows, item_names))
	var short := short_of(band)
	if short > 0:
		var note := _label(HudBattleVocab.TOE_MILITIA_SHORT_FORMAT % short, HudStyle.WARN,
			HudBattleVocab.CARD_SMALL_FONT_SIZE)
		note.name = "MilitiaNote"
		column.add_child(note)
	popup.add_child(column)
	popup.popup_hide.connect(popup.queue_free)
	host.add_child(popup)
	popup.popup_centered()
	return popup

## The war-party form: how many of the militia and how many turns of food, then the button that arms the MAP pick for
## the target (`targeting.md`) -- the click on a band commits. `on_pick(count, food)` arms it; the form closes first so
## it never floats over the map being clicked.
## A non-empty `send_text` makes it the form of a send already aimed (soldiers sent at a source another people
## works): the button reads that and calls `on_pick` at once, with no map pick after it.
static func open_war_party(host: Node, band: Dictionary, on_pick: Callable, send_text: String = "",
		send_tip: String = "") -> PopupPanel:
	var popup := PopupPanel.new()
	popup.name = WAR_PARTY_POPOVER_NAME
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(HudBattleVocab.MILITIA_POPOVER_WIDTH, 0.0)
	column.add_theme_constant_override("separation", HudBattleVocab.TOE_ROW_SEPARATION * 2)
	column.add_child(_label(HudBattleVocab.WAR_PARTY_TITLE, HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	var count_row := HBoxContainer.new()
	count_row.add_child(_label(HudBattleVocab.WAR_PARTY_COUNT_KEY, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	var spin := SpinBox.new()
	spin.name = HudBattleVocab.WAR_PARTY_NODE_COUNT
	var cap := war_party_cap(band)
	spin.min_value = 1
	spin.max_value = maxi(cap, 1)
	spin.step = 1
	spin.value = clampi(cap, 1, maxi(cap, 1))
	spin.editable = cap > 0
	spin.custom_minimum_size = Vector2(HudBattleVocab.WAR_PARTY_SPIN_WIDTH, 0.0)
	HudStyle.apply_line_edit(spin.get_line_edit())
	count_row.add_child(spin)
	var can_go := _label(HudArmyVocab.WAR_PARTY_CAN_GO_FORMAT % cap if cap > 0 else HudArmyVocab.WAR_PARTY_NONE_CAN_GO,
		HudStyle.INK_DIM if cap > 0 else HudStyle.WARN, HudBattleVocab.CARD_SMALL_FONT_SIZE)
	can_go.name = HudBattleVocab.WAR_PARTY_NODE_CAN_GO
	if cap > 0:
		count_row.add_child(can_go)
	column.add_child(count_row)
	if cap <= 0:
		can_go.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		can_go.custom_minimum_size = Vector2(HudBattleVocab.MILITIA_POPOVER_WIDTH, 0.0)
		column.add_child(can_go)
	var food_row := HBoxContainer.new()
	food_row.add_child(_label(HudBattleVocab.WAR_PARTY_FOOD_KEY, HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	var food := LineEdit.new()
	food.name = HudBattleVocab.WAR_PARTY_NODE_FOOD
	food.placeholder_text = HudBattleVocab.WAR_PARTY_FOOD_PLACEHOLDER
	food.custom_minimum_size = Vector2(HudBattleVocab.WAR_PARTY_SPIN_WIDTH, 0.0)
	HudStyle.apply_line_edit(food)
	food_row.add_child(food)
	column.add_child(food_row)
	var buttons := HBoxContainer.new()
	var pick := Button.new()
	pick.name = HudBattleVocab.WAR_PARTY_NODE_SEND
	pick.text = send_text if send_text != "" else HudArmyVocab.PICK_BUTTON_TEXT
	pick.tooltip_text = send_tip if send_text != "" else HudArmyVocab.PICK_BUTTON_TOOLTIP
	pick.focus_mode = Control.FOCUS_NONE
	pick.disabled = cap <= 0
	HudStyle.apply_button(pick, "primary")
	pick.pressed.connect(func() -> void:
		var turns := food.text.strip_edges()
		var count := int(spin.value)
		var food_turns := int(turns) if turns.is_valid_int() and int(turns) > 0 else 0
		popup.hide()
		on_pick.call(count, food_turns))
	buttons.add_child(pick)
	var cancel := Button.new()
	cancel.text = HudBattleVocab.WAR_PARTY_CANCEL
	cancel.focus_mode = Control.FOCUS_NONE
	HudStyle.apply_button(cancel, "ghost")
	cancel.pressed.connect(func() -> void: popup.hide())
	buttons.add_child(cancel)
	column.add_child(buttons)
	popup.add_child(column)
	popup.popup_hide.connect(popup.queue_free)
	host.add_child(popup)
	popup.popup_centered()
	return popup


## The answer bar: the share who can answer in ink, then the share who cannot as amber HATCHING (diagonal stripes drawn here, no
## texture), on a track. Any size of militia is one bar.
class AnswerBar extends Control:
	const HEIGHT := 8.0
	const RADIUS := 3
	const STRIPE_PERIOD := 6.0
	const STRIPE_WIDTH := 3.0
	## The hatching's gap is the amber darkened by this much.
	const GAP_DARKEN := 0.6
	var ready_share := 0.0
	var short_share := 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(0.0, HEIGHT)

	func _draw() -> void:
		var track := StyleBoxFlat.new()
		track.bg_color = HudStyle.LINE_SOFT
		track.set_corner_radius_all(RADIUS)
		draw_style_box(track, Rect2(Vector2.ZERO, size))
		var ready_width := clampf(ready_share, 0.0, 1.0) * size.x
		var short_width := clampf(short_share, 0.0, 1.0 - clampf(ready_share, 0.0, 1.0)) * size.x
		if ready_width > 0.0:
			draw_rect(Rect2(0.0, 0.0, ready_width, size.y), HudStyle.INK)
		if short_width <= 0.0:
			return
		var area := Rect2(ready_width, 0.0, short_width, size.y)
		draw_rect(area, HudStyle.WARN.darkened(GAP_DARKEN))
		var clip := PackedVector2Array([area.position, Vector2(area.end.x, area.position.y), area.end,
			Vector2(area.position.x, area.end.y)])
		var x := area.position.x - size.y
		while x < area.end.x:
			var stripe := PackedVector2Array([Vector2(x, area.end.y), Vector2(x + STRIPE_WIDTH, area.end.y),
				Vector2(x + STRIPE_WIDTH + size.y, area.position.y), Vector2(x + size.y, area.position.y)])
			for piece in Geometry2D.intersect_polygons(stripe, clip):
				draw_colored_polygon(piece, HudStyle.WARN)
			x += STRIPE_PERIOD


## The fight chip's glyph: two crossed strokes in danger red.
class CrossedSwordsGlyph extends Control:
	const EDGE := 14.0
	const INSET := 2.0
	const STROKE := 2.0
	func _init() -> void:
		custom_minimum_size = Vector2(EDGE, EDGE)

	func _draw() -> void:
		draw_line(Vector2(INSET, INSET), Vector2(EDGE - INSET, EDGE - INSET), HudStyle.DANGER, STROKE, true)
		draw_line(Vector2(EDGE - INSET, INSET), Vector2(INSET, EDGE - INSET), HudStyle.DANGER, STROKE, true)
