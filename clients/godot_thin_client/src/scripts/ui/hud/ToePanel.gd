extends BattleCard
class_name ToePanel

## **THE TABLE OF EQUIPMENT** (`docs/plan_battles.md`): what the army and the militia would take into
## a battle, one row per (stance, weapon) from the cohort's `army_toe` / `militia_toe`. It renders the
## sim's muster and derives nothing: the head counts are the sim's, never a client sum. Opened from
## the Warrior card's TOE link, by `BattleController`.
##
## Two tabs, Army and Militia; the tab is VIEW state held here and survives the per-snapshot rebuild.

const PAYLOAD_ARMY_ROWS := "army_rows"
const PAYLOAD_MILITIA_ROWS := "militia_rows"
const PAYLOAD_MILITIA_CALL := "militia_call"
const PAYLOAD_MILITIA_SHORT := "militia_short"
const PAYLOAD_ITEM_NAMES := "item_names"

var _tab: String = HudBattleVocab.GROUP_ARMY
var _payload: Dictionary = {}

func _ready() -> void:
	configure("ToePanel", HudBattleVocab.TOE_TITLE, HudBattleVocab.TOE_WIDTH, HudBattleVocab.TOE_PLACEMENT_X)

func current_tab() -> String:
	return _tab

func select_tab(tab: String) -> void:
	if not HudBattleVocab.GROUPS_ORDERABLE.has(tab):
		return
	_tab = tab
	render(_payload)

func render(payload: Dictionary) -> void:
	_payload = payload
	var body := fresh_body()
	var army_rows: Array = payload.get(PAYLOAD_ARMY_ROWS, [])
	var militia_rows: Array = payload.get(PAYLOAD_MILITIA_ROWS, [])
	body.add_child(_build_tabs(_head_count(army_rows), _head_count(militia_rows)))
	var rows: Array = army_rows if _tab == HudBattleVocab.GROUP_ARMY else militia_rows
	var note := ""
	if _tab == HudBattleVocab.GROUP_MILITIA:
		var call := String(payload.get(PAYLOAD_MILITIA_CALL, HudBattleVocab.MILITIA_CALL_NONE))
		var short := int(payload.get(PAYLOAD_MILITIA_SHORT, 0))
		if call == HudBattleVocab.MILITIA_CALL_NONE:
			note = HudBattleVocab.TOE_MILITIA_NONE
		elif short > 0:
			note = HudBattleVocab.TOE_MILITIA_SHORT_FORMAT % short
	if rows.is_empty():
		body.add_child(_hint(HudBattleVocab.TOE_EMPTY, HudStyle.INK_FAINT))
	else:
		body.add_child(_build_grid(rows, payload.get(PAYLOAD_ITEM_NAMES, {}) as Dictionary))
	if note != "":
		body.add_child(_hint(note, HudStyle.WARN))
	present()

func _head_count(rows: Array) -> int:
	var total := 0.0
	for row in rows:
		total += float((row as Dictionary).get(HudBattleVocab.TOE_ROW_COUNT_KEY, 0.0))
	return roundi(total)

func _build_tabs(army_n: int, militia_n: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "ToeTabs"
	row.add_theme_constant_override("separation", HudBattleVocab.TOE_TAB_SEPARATION)
	var specs := [
		[HudBattleVocab.GROUP_ARMY, HudBattleVocab.TOE_TAB_FORMAT % [HudBattleVocab.TOE_TAB_ARMY, army_n],
			HudBattleVocab.TOE_TAB_TOOLTIP_ARMY],
		[HudBattleVocab.GROUP_MILITIA, HudBattleVocab.TOE_TAB_FORMAT % [HudBattleVocab.TOE_TAB_MILITIA, militia_n],
			HudBattleVocab.TOE_TAB_TOOLTIP_MILITIA],
	]
	for spec in specs:
		var tab := Button.new()
		tab.name = "Tab_" + String(spec[0])
		tab.text = String(spec[1])
		tab.tooltip_text = String(spec[2])
		tab.focus_mode = Control.FOCUS_NONE
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		HudStyle.apply_button(tab, "primary" if spec[0] == _tab else "ghost")
		var which: String = spec[0]
		tab.pressed.connect(func() -> void: select_tab(which))
		row.add_child(tab)
	return row

func _build_grid(rows: Array, item_names: Dictionary) -> GridContainer:
	var grid := GridContainer.new()
	grid.name = "ToeGrid"
	grid.columns = HudBattleVocab.TOE_HEADERS.size()
	grid.add_theme_constant_override("h_separation", HudBattleVocab.TOE_COLUMN_SEPARATION)
	grid.add_theme_constant_override("v_separation", HudBattleVocab.TOE_ROW_SEPARATION)
	for header in HudBattleVocab.TOE_HEADERS:
		grid.add_child(_cell(String(header), HudStyle.INK_FAINT, HudBattleVocab.CARD_SMALL_FONT_SIZE))
	for row_variant in rows:
		var row: Dictionary = row_variant
		var item := String(row.get(HudBattleVocab.TOE_ROW_ITEM_KEY, ""))
		var bare := item == ""
		var weapon := HudBattleVocab.TOE_BARE_HANDS if bare \
			else String(item_names.get(item, item)).capitalize()
		var stance := String(row.get(HudBattleVocab.TOE_ROW_STANCE_KEY, ""))
		grid.add_child(_cell(weapon, HudStyle.WARN if bare else HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_cell(String(HudBattleVocab.TOE_STANCE_LABELS.get(stance, stance)),
			HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_cell(str(roundi(float(row.get(HudBattleVocab.TOE_ROW_COUNT_KEY, 0.0)))),
			HudStyle.INK, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_cell(_stat(row.get(HudBattleVocab.TOE_ROW_ATTACK_KEY, 0.0)),
			HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
		grid.add_child(_cell(_stat(row.get(HudBattleVocab.TOE_ROW_DEFENSE_KEY, 0.0)),
			HudStyle.INK_DIM, HudBattleVocab.CARD_ROW_FONT_SIZE))
	return grid

func _stat(value: Variant) -> String:
	return String.num(float(value), HudBattleVocab.TOE_STAT_DECIMALS)

func _cell(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", ink)
	return label

func _hint(text: String, ink: Color) -> Label:
	var label := HudWidgets.alloc_hint_label(text)
	label.add_theme_color_override("font_color", ink)
	return label
