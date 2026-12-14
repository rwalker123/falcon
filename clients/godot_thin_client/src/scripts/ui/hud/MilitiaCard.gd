class_name MilitiaCard
extends RefCounted

## **THE BAND'S MILITIA CARD** (`docs/plan_battles.md`, "Governments raise soldiers"). A band has no soldiers, only
## its militia: a count of workers who answer the call when the camp is attacked. All-`static`, stateless: the card is
## built from the band's cohort row and every act it offers is a Callable the caller handed in, so this file reads
## state and emits nothing.
##
## The card is a count stepper, the amber `⚠ N short of weapons` alert (pressing it opens the militia's equipment
## grid), one line saying what its tribe or city levies from the band, and -- for a band in no tribe -- `War party…`,
## which sends some of the militia out on a raid.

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
static func open_war_party(host: Node, band: Dictionary, on_pick: Callable) -> PopupPanel:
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
	pick.text = HudArmyVocab.PICK_BUTTON_TEXT
	pick.tooltip_text = HudArmyVocab.PICK_BUTTON_TOOLTIP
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
