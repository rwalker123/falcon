extends RefCounted

## **THE THREE PARTY FORMS IN THE BIG VIEW** (Scout, Trade, Split): each opens there with the card shut,
## holds every choice at the three sizes with no scroll bar, nothing under 18 px and no press on another,
## is worked by the keys, and comes back as it was from a cancelled map pick. A frame of each choice.


## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 176

const TradeCh := preload("res://tools/ui_preview/chapters/trade.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const LONG_NAME := "Redwaterfordcrossingfolk"
const MANY_HANDS := 72
const BIG_AMOUNT := 1234.0
const LEAST_FONT := 18
## Each form and the choice it stands in: `[tag, mission, spinner id, choice]`.
const CHOICES := [
	["scout", "scout", "", ""],
	["scout_give", "scout", "strangers", HudDealingsVocab.STRANGERS_GIVE],
	["scout_offer", "scout", "strangers", HudDealingsVocab.STRANGERS_OFFER],
	["trade", "trade", "", ""],
	["trade_offer", "trade", "mode", HudDealingsVocab.TRADE_MODE_OFFER],
	["trade_propose", "trade", "mode", HudDealingsVocab.TRADE_MODE_PROPOSE],
	["split", "split", "", ""],
]

var h
var _trade


func run(harness) -> void:
	h = harness
	_trade = TradeCh.new()
	_trade.h = harness
	h._hud._jobs.close()
	# The band's panel stands, as it does in play: without one the HUD writes the band into the card.
	var panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(panel)
	panel.set_dock(SIDE_BOTTOM)
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, panel.current_reservation_size(), false)
	for size: Vector2i in CANVASES:
		h._canvas_size = size
		await h._settle()
		for choice: Array in CHOICES:
			await _open(String(choice[1]))
			if String(choice[0]) in ["trade_offer", "trade_propose"]:
				h._hud._bandpanel._set_trade_destination(int(_trade._neighbour_band()["band_id"]))
				await h._settle()
			var tag := "%s %dx%d" % [choice[0], size.x, size.y]
			if String(choice[2]) != "":
				await Readout.choose(h, String(choice[2]), String(choice[3]))
				h._assert_hud("%s: the spinner steps to it" % tag,
					Readout.form_chosen(h, String(choice[2])) == String(choice[3]))
			await _assert_stands(tag)
			await h._save("form_%s_%dx%d" % [choice[0], size.x, size.y])
			await _close()
	h._canvas_size = CANVASES[1]
	# The band dock at the top and at the right, on the forms that hold the most.
	for edge: int in [SIDE_TOP, SIDE_RIGHT]:
		panel.set_dock(edge)
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, panel.current_reservation_size(), false)
		await h._settle()
		for choice: Array in [CHOICES[1], CHOICES[5], CHOICES[6]]:
			await _open(String(choice[1]))
			if String(choice[2]) != "":
				await Readout.choose(h, String(choice[2]), String(choice[3]))
			var tag := "%s dock %d" % [choice[0], edge]
			await _assert_stands(tag)
			await h._save("form_%s_dock%d" % [choice[0], edge])
			await _close()
		h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", edge, 0.0, false)
	panel.set_dock(SIDE_BOTTOM)
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, panel.current_reservation_size(), false)
	await _keys()
	await _picks()
	h.MAIN_SCRIPT.push_hud_strip(h._hud, &"band_panel", SIDE_BOTTOM, 0.0, false)
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	h._hud.update_treaties({"treaties": [], "standing_links": []})
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()


func _forms() -> BandFormController:
	return h._hud._jobs.forms


## The view stands inside the window on its foot, with no scroll bar, small words or presses on presses.
func _assert_stands(tag: String) -> void:
	var view := _forms().view
	var window: Rect2 = h.get_viewport().get_visible_rect()
	h._assert_hud("%s: opens in the big view, the card shut" % tag,
		_forms().is_open() and view.visible and not h._hud.is_detail_card_open())
	h._assert_hud("%s: the view lies inside the window (%s)" % [tag, view.get_global_rect()],
		window.grow(1.0).encloses(view.get_global_rect()))
	var scrolling := view.find_children("*", "ScrollContainer", true, false)
	h._assert_hud("%s: no scroll bar" % tag, scrolling.is_empty())
	var small: Array = []
	var presses: Array[Button] = []
	var outside: Array = []
	for node: Node in view.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree() or control.is_queued_for_deletion():
			continue
		if control is Button or control is Label:
			if control.get_theme_font_size("font_size") < LEAST_FONT and String(control.get("text")) != "":
				small.append(control.get("text"))
			if not view.get_global_rect().grow(1.0).encloses(control.get_global_rect()):
				outside.append("%s %s" % [control.get("text"), control.get_global_rect()])
		if control is Button:
			presses.append(control as Button)
	var crossed: Array = []
	for index in presses.size():
		for other in range(index + 1, presses.size()):
			if presses[index].get_global_rect().grow(-1.0).intersects(presses[other].get_global_rect().grow(-1.0)):
				crossed.append([presses[index].name, presses[other].name])
	h._assert_hud("%s: nothing under %d px %s" % [tag, LEAST_FONT, small], small.is_empty())
	h._assert_hud("%s: every word and press is inside the view %s" % [tag, outside], outside.is_empty())
	h._assert_hud("%s: no press stands on another %s" % [tag, crossed], crossed.is_empty())


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		h.get_viewport().push_input(event)
	await h._settle()


func _focused() -> Control:
	var owner: Control = h.get_viewport().gui_get_focus_owner()
	return owner if owner != null and _forms().view.is_ancestor_of(owner) else null


## Focus starts on a setting, the arrows move it, Enter presses it.
func _keys() -> void:
	await _open("split")
	var first := _focused()
	h._assert_hud("keys: focus starts in the form (%s)" % (first.name if first != null else &""), first != null)
	var first_name: StringName = first.name if first != null else &""
	var workers := int(Readout.form_block(h, "party").get("count", 0))
	await _key(KEY_ENTER)
	h._assert_hud("keys: Enter presses it (%d to %d)" % [workers, int(Readout.form_block(h, "party").get("count", 0))],
		int(Readout.form_block(h, "party").get("count", 0)) != workers)
	var held := _focused()
	h._assert_hud("keys: …and focus is still shown on the redrawn form (%s)" % (held.name if held != null else &""),
		held != null and held.name == first_name)
	await _key(KEY_RIGHT)
	var second := _focused()
	h._assert_hud("keys: Right moves to the next press (%s)" % (second.name if second != null else &""),
		second != null and second.name != first_name)
	await _close()


## `Choose where` and `Choose who` close the view for the map, and a cancel brings the form back as it was.
func _picks() -> void:
	await _open("scout")
	await Readout.choose(h, "strangers", HudDealingsVocab.STRANGERS_GIVE)
	var add: Array[Button] = []
	for button: Button in _presses(HudWidgets.CARGO_CONTROL_META):
		if not button.disabled and String(button.get_meta(HudWidgets.CARGO_CONTROL_META)) == HudWidgets.CARGO_CONTROL_PLUS:
			add.append(button)
	h._assert_hud("pick: the pack offers a good to load", not add.is_empty())
	if add.is_empty():
		await _close()
		return
	add[0].pressed.emit()
	await h._settle()
	var before: Dictionary = _forms().view.model().duplicate(true)
	(_forms().view.find_child("Go", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("pick: Choose where closes the view for the map",
		not _forms().is_open() and h._hud.is_targeting_active())
	h._hud.cancel_active_targeting()
	await h._settle()
	h._assert_hud("pick: a cancel brings the scout form back as it was",
		_forms().is_open() and _forms().view.model().get("blocks") == before.get("blocks"))
	await _close()
	await _open("trade")
	var choose := _presses(HudWidgets.FIELD_CLEAR_META)
	if not choose.is_empty():
		choose[0].pressed.emit()
		await h._settle()
	var who := _presses(BandPanelController.TRADE_DESTINATION_UNSET_META)
	h._assert_hud("pick: with no one chosen the form offers Choose who", who.size() == 1)
	if who.size() == 1:
		who[0].pressed.emit()
		await h._settle()
		h._assert_hud("pick: …which closes the view for the map",
			not _forms().is_open() and h._hud.is_targeting_active())
		h._hud.cancel_active_targeting()
		await h._settle()
		h._assert_hud("pick: a cancel brings the trade form back", _forms().is_open())
	await _close()


## The form's buttons carrying `meta`.
func _presses(meta: StringName) -> Array[Button]:
	var out: Array[Button] = []
	for node: Node in _forms().view.find_children("*", "Button", true, false):
		if node.has_meta(meta) and not node.is_queued_for_deletion():
			out.append(node as Button)
	return out


func _close() -> void:
	h._hud._bandpanel.close_verb_form()
	await h._settle()


## The fullest facts a form stands on: a long name, many hands, a four-digit pile.
func _band() -> Dictionary:
	var band: Dictionary = _trade._shipper_band()
	band["name"] = LONG_NAME
	band["id"] = LONG_NAME
	band["idle_workers"] = MANY_HANDS
	band["working_age"] = MANY_HANDS
	band["labor_assignments"] = []
	band["stores"] = {"provisions": BIG_AMOUNT}
	return band


func _open(mission: String) -> void:
	var band := _band()
	h._hud.release_selection()
	h._hud.update_band_alerts([band, _trade._neighbour_band()])
	h._hud.update_connections(_trade._connections())
	# A kept road to the neighbour, without which A trade is not open.
	h._hud.update_treaties({"treaties": [], "standing_links": [{"viewer_band": int(band["band_id"]),
		"other_band": int(_trade._neighbour_band()["band_id"]), "other_faction": 0}]})
	# The band picked on its own hex, as the map picks it, so the hex's panel stands.
	var picked := band.duplicate(true)
	var tile: Dictionary = BaseFx.food_tile_fixture()
	var at := SourceForecast.band_tile(band)
	tile["x"] = at.x
	tile["y"] = at.y
	tile["units"] = [band]
	picked["tile_info"] = tile
	h._show_tile(tile)
	h._hud.show_unit_selection(picked)
	# The card as play leaves it: never asked for.
	h._hud.set_detail_card_open(false)
	await h._settle()
	h._hud._bandpanel.dispatch_verb(mission, band)
	await h._settle()
	await h._settle()
