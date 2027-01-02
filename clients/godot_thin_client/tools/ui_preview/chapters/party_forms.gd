extends RefCounted

## **THE THREE PARTY FORMS IN THE BIG VIEW** (Scout, Trade, Split): each opens there with the card shut,
## holds every choice at the three sizes with no scroll bar, nothing under 18 px and no press on another,
## is worked by the keys, and comes back as it was from a cancelled map pick. A frame of each choice.


## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const Job_readouts := preload("res://tools/ui_preview/job_readouts.gd")
const EXPECTED_CHECKPOINTS := 185

const TradeCh := preload("res://tools/ui_preview/chapters/trade.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")
const CANVASES: Array[Vector2i] = [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const LONG_NAME := "Redwaterfordcrossingfolk"
const MANY_HANDS := 72
const MANY_CHILDREN := 46
const BIG_AMOUNT := 1234.0
## Presses a form is given, and how many each control takes.
const HOLD_PRESSES := 60
const HOLD_SHARE := 3
const LEAST_FONT := 18
## The party picked, the idle hands a later snapshot leaves, and the hex a scout is sent to.
const PICKED_HANDS := 5
const SPLIT_FEWEST := 4
const FEWER_HANDS := 2
const PICK_TILE := Vector2i(30, 12)
const STRIP_ID := &"party_forms_strip"
const SHORT_ROOM_ID := &"short_room"
const SHORT_ROOM_STRIP := 418.0
const STRIP_WIDTH := 600.0
const TYPED := "3"
const TYPED_NEXT := "2"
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
	# A strip taken off the foot of the room, so the forms are judged where the room is short.
	h._hud.set_reserved_inset(SHORT_ROOM_ID, SIDE_BOTTOM, SHORT_ROOM_STRIP)
	# The three sizes are the game's own: the interface scale applies as it does in play.
	UiScaler.fit_in_harness = true
	UiScaler.apply()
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
	await _strangers_words()
	await _holds()
	await _keys()
	await _words_and_focus()
	await _picks()
	await _pick_across_snapshots()
	await _pick_over_stage()
	await _typing()
	await _room_changes()
	h._hud.set_reserved_inset(SHORT_ROOM_ID, SIDE_BOTTOM, 0.0)
	h._hud.set_band_city_panel(null)
	panel.queue_free()
	h._hud.update_treaties({"treaties": [], "standing_links": []})
	h._canvas_size = h.PREVIEW_CANVAS_SIZE
	await h._settle()
	UiScaler.fit_in_harness = false
	UiScaler.apply()
	await h._settle()


## What the scouts do with strangers, in the player's words: no text or hover of the form says `pack`.
func _strangers_words() -> void:
	await _open("scout")
	for choice: Array in [
			[HudDealingsVocab.STRANGERS_KEEP, "Do nothing", "They go on their way."],
			[HudDealingsVocab.STRANGERS_GIVE, "Give them goods",
				"They give these goods to the first people they meet."],
			[HudDealingsVocab.STRANGERS_OFFER, "Offer a trade",
				"They offer these goods to the first people they meet, to trade."]]:
		await Readout.choose(h, "strangers", String(choice[0]))
		var said := PackedStringArray()
		for node: Node in _forms().view.find_children("*", "Control", true, false):
			var control := node as Control
			if control.is_queued_for_deletion():
				continue
			said.append(control.tooltip_text)
			if control is Label or control is Button:
				said.append(String(control.get("text")))
		var words := "\n".join(said)
		h._assert_hud("scout %s: `%s`, `%s`, and no `pack` (%s)" % [choice[0], choice[1], choice[2],
			words.replace("\n", " / ")], words.contains(String(choice[1])) and words.contains(String(choice[2]))
			and not words.to_lower().contains("pack"))
		if String(choice[0]) != HudDealingsVocab.STRANGERS_KEEP:
			h._assert_hud("scout %s: no goods yet is said as a fact" % choice[0], words.contains("No goods chosen yet"))
	await _close()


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
	var fault := Job_readouts.big_fade_fault(h._hud)
	h._assert_hud("%s: its top fades into the map %s" % [tag, fault], fault == "")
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


## Every press of each form, and what stood before it compared with what stands after.
func _holds() -> void:
	for mission: String in ["scout", "trade", "split"]:
		await _open(mission)
		var moved: Array = []
		var pressed := {}
		var count := 0
		for turn in HOLD_PRESSES:
			var next := _unpressed(pressed)
			if next == null:
				break
			var id := String(next.get_meta(BandFormView.FOCUS_META, next.name))
			pressed[id] = int(pressed.get(id, 0)) + 1
			var before := _places()
			next.pressed.emit()
			await h._settle()
			await h._settle()
			count += 1
			if not _forms().is_open():
				break
			var after := _places()
			for key: String in before:
				if after.has(key) and not (before[key] as Rect2).is_equal_approx(after[key]):
					moved.append("%s pressing %s: %s -> %s" % [key, id, before[key], after[key]])
			if not moved.is_empty():
				break
		h._assert_hud("%s: %d presses move no part and keep the panel's height %s" % [mission, count,
			moved.slice(0, 3)], count > 0 and moved.is_empty())
		await _close()


## The view and every press on it, by name.
func _places() -> Dictionary:
	var view := _forms().view
	var out := {"view": view.get_global_rect()}
	for button: Node in view.find_children("*", "Button", true, false):
		var id := String(button.get_meta(BandFormView.FOCUS_META, ""))
		if id != "" and not button.is_queued_for_deletion() and (button as Button).is_visible_in_tree():
			out[id] = (button as Button).get_global_rect()
	return out


## The next setting not yet pressed its share: none that sends, closes or turns a page.
func _unpressed(pressed: Dictionary) -> Button:
	for button: Node in _forms().view.find_children("*", "Button", true, false):
		var press := button as Button
		var id := String(press.get_meta(BandFormView.FOCUS_META, press.name))
		if press.is_queued_for_deletion() or not press.is_visible_in_tree() or press.disabled \
				or press.name == &"Go" or id == "to" or id.to_lower().contains("close") or id.contains("page") \
				or int(pressed.get(id, 0)) >= HOLD_SHARE:
			continue
		return press
	return null


## Focus starts on a setting, the arrows move it, Enter presses it.
func _keys() -> void:
	await _open("split")
	var fewest := SPLIT_FEWEST
	var home: Dictionary = h._hud._bandpanel.verb_band()
	home[HudComposeVocab.SPLIT_MIN_WORKERS_KEY] = fewest
	await _close()
	h._hud._bandpanel.dispatch_verb("split", home)
	await h._settle()
	await h._settle()
	var party := Readout.form_block(h, "party")
	h._assert_hud("a split opens at the fewest a new band may start with (%s of %d)" % [party.get("count"), fewest],
		fewest > 1 and int(party.get("count", 0)) == fewest)
	var one := SplitFormModel.build({"workers": 1, "pool": 9, "blocked": "", "from": "Rushford", "stage": "",
		"stays_people": 9, "goes_people": 1, "tooltip": ""})
	h._assert_hud("…and one of them is `1 person` (%s)" % one["blocks"][1]["words"],
		String(one["blocks"][1]["words"]) == "hand goes, 1 person in all")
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
	h._hud._bandpanel._clear_trade_destination()
	await h._settle()
	var who := _presses(BandPanelController.TRADE_DESTINATION_UNSET_META)
	h._assert_hud("pick: with no one chosen the form offers Choose who", who.size() == 1)
	if who.size() == 1:
		var seen: Array[Dictionary] = []
		var hear := func(info: Dictionary) -> void: seen.append(info)
		h._hud.targeting_changed.connect(hear)
		who[0].pressed.emit()
		await h._settle()
		h._hud.targeting_changed.disconnect(hear)
		h._assert_hud("pick: …which closes the view for the map",
			not _forms().is_open() and h._hud.is_targeting_active())
		var banner: String = h._hud._targeting.banner_text()
		h._assert_hud("pick: the banner says who to trade with (%s)" % banner,
			banner.contains("click a band to trade with") and not banner.contains("scout"))
		var rings: Array = (seen[-1] if not seen.is_empty() else {}).get(
			TargetingController.TARGETING_HIGHLIGHT_TILES_KEY, [])
		var known: Array = h._hud._targeting.known_band_tiles(_band())
		h._assert_hud("pick: the known bands are ringed while choosing (%s of %s)" % [rings, known],
			not known.is_empty() and rings == known)
		h._hud.cancel_active_targeting()
		await h._settle()
		h._assert_hud("pick: a cancel brings the trade form back", _forms().is_open())
	await _close()


## A snapshot while the map is up re-takes the party, and the click sends what the band has now.
func _pick_across_snapshots() -> void:
	var sent: Array[Dictionary] = []
	var trades: Array[Dictionary] = []
	var hear := func(payload: Dictionary) -> void: sent.append(payload)
	var hear_trade := func(payload: Dictionary) -> void: trades.append(payload)
	h._hud.send_expedition_requested.connect(hear)
	h._hud.send_trade_expedition_requested.connect(hear_trade)

	await _open("scout")
	h._hud._bandpanel.form_step_workers(PICKED_HANDS - 1)
	await h._settle()
	await _go()
	await _snapshot(FEWER_HANDS)
	h._assert_hud("pick: fewer idle hands leaves the scout pick up", h._hud.is_targeting_active())
	h._hud._targeting.try_dispatch({"x": PICK_TILE.x, "y": PICK_TILE.y})
	await h._settle()
	var line := String(h.MAIN_SCRIPT.format_send_expedition(sent[-1]).get("line", "")) if not sent.is_empty() else ""
	h._assert_hud("pick: …and the click sends the hands there are now (%s)" % line,
		sent.size() == 1 and int(sent[0]["party_workers"]) == FEWER_HANDS and line.begins_with("send_expedition "))

	await _open("scout")
	await _go()
	await _snapshot(0)
	var go := _forms().view.find_child("Go", true, false) as Button if _forms().is_open() else null
	h._assert_hud("pick: nobody idle takes the pick down and brings the form back",
		_forms().is_open() and not h._hud.is_targeting_active())
	h._assert_hud("pick: …with its button dim and saying why (%s)" % (go.tooltip_text if go != null else ""),
		go != null and go.disabled and go.tooltip_text.begins_with(HudFormVocab.NO_HANDS))
	await _close()

	# Opened with nobody idle at all: the same dim button.
	await _open("trade")
	await _snapshot(0)
	go = _forms().view.find_child("Go", true, false) as Button
	h._assert_hud("trade with nobody idle: the button is dim and says why (%s)" % go.tooltip_text,
		go.disabled and go.tooltip_text.begins_with(HudFormVocab.NO_HANDS))
	await _close()

	await _open("trade")
	h._hud._bandpanel._clear_trade_destination()
	await h._settle()
	_presses(BandPanelController.TRADE_DESTINATION_UNSET_META)[0].pressed.emit()
	await h._settle()
	await _snapshot(FEWER_HANDS)
	var at: Vector2i = h._hud._targeting.known_band_tiles(_band())[0]
	h._hud._targeting.try_dispatch({"x": at.x, "y": at.y})
	await h._settle()
	await h._settle()
	h._assert_hud("pick: a click on a known band brings the trade form back with it chosen",
		_forms().is_open() and not h._hud.is_targeting_active()
		and _presses(BandPanelController.TRADE_DESTINATION_UNSET_META).is_empty())
	var add := _loaders()
	if not add.is_empty():
		add[0].pressed.emit()
		await h._settle()
	await _go()
	var shipped := String(h.MAIN_SCRIPT.format_send_trade_expedition(trades[-1]).get("line", "")) \
		if not trades.is_empty() else ""
	h._assert_hud("pick: …and it sends (%s)" % shipped, trades.size() == 1
		and shipped.begins_with("send_trade_expedition "))
	await _close()
	h._hud.send_expedition_requested.disconnect(hear)
	h._hud.send_trade_expedition_requested.disconnect(hear_trade)


## A party past the free hands says what it takes, a kit short of one is said in plain ink, and focus
## handed over after a press of the mouse is held without being drawn.
func _words_and_focus() -> void:
	var state := {"workers": 20, "idle": 66, "free": 12, "from": "Rushford", "strangers": "keep", "no_hands": ""}
	var words := String(ScoutFormModel.build(state)["blocks"][0]["words"])
	h._assert_hud("a party past the free hands says who can go and what it takes (%s)" % words,
		words == "go, of 66 who can go\ntakes 8 from other work")
	state["workers"] = 5
	words = String(ScoutFormModel.build(state)["blocks"][0]["words"])
	h._assert_hud("…and one within them takes nothing (%s)" % words, words == "go, of 66 who can go")
	var split := String(SplitFormModel.build({"workers": 20, "pool": 66, "free": 12, "blocked": "",
		"from": "Rushford", "stage": "", "stays_people": 9, "goes_people": 30, "tooltip": ""})["blocks"][1]["words"])
	h._assert_hud("…a split says the same (%s)" % split, split.ends_with("\ntakes 8 from other work"))
	await _open("scout")
	var view: BandFormView = _forms().view
	var model := view._model.duplicate(true)
	for block: Dictionary in model["blocks"]:
		var kit: Dictionary = block.get("with", block)
		if String(kit["kind"]) == "kit":
			kit["short"] = "0 of 1 ready"
	view.show_model(model, view._room)
	await h._settle()
	var short: Array = _forms().view.find_children("*", "Label", true, false).filter(
		func(label: Node) -> bool: return label.has_meta(KitRoster.KIT_HINT_META) and (label as Label).visible)
	h._assert_hud("a kit one short is not said in danger ink (%d)" % short.size(), not short.is_empty()
		and (short[0] as Label).get_theme_color("font_color") != LookStyle.DANGER)
	await _close()
	await _press_mouse()
	await _open("trade")
	var held := _focused()
	h._assert_hud("after a press of the mouse the focus is not drawn (%s)" % (held.name if held != null else &""),
		held != null and not held.has_focus(true))
	await _close()
	await _key(KEY_SHIFT)
	await _open("trade")
	held = _focused()
	h._assert_hud("…and after a key it is", held != null and held.has_focus(true))
	await _close()


## A press and release of the mouse on nothing.
func _press_mouse() -> void:
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_RIGHT
		click.pressed = down
		h.get_viewport().push_input(click)
	await h._settle()


func _go() -> void:
	(_forms().view.find_child("Go", true, false) as Button).pressed.emit()
	await h._settle()


func _snapshot(idle: int) -> void:
	var band := _band()
	band["idle_workers"] = idle
	band["working_age"] = idle
	h._hud.update_band_alerts([band, _trade._neighbour_band()])
	await h._settle()
	await h._settle()


## The live `+` presses of the goods rows.
func _loaders() -> Array[Button]:
	var out: Array[Button] = []
	for button: Button in _presses(HudWidgets.CARGO_CONTROL_META):
		if not button.disabled and String(button.get_meta(HudWidgets.CARGO_CONTROL_META)) == HudWidgets.CARGO_CONTROL_PLUS:
			out.append(button)
	return out


## A stage surface the form covered stays aside for the map pick, and comes back when the form is done with.
func _pick_over_stage() -> void:
	h._hud.open_knowledge_panel()
	await h._settle()
	var stage: StageController = h._hud.stage()
	var showing := stage.showing_id()
	h._assert_hud("stage: a surface stands before the scout form", showing != "" and not stage.is_suspended())
	await _open("scout")
	await _go()
	h._assert_hud("stage: it stays aside through Choose where (%s)" % showing,
		h._hud.is_targeting_active() and stage.is_suspended())
	h._hud.cancel_active_targeting()
	await h._settle()
	h._assert_hud("stage: …and aside under the form that comes back", _forms().is_open() and stage.is_suspended())
	await _close()
	h._assert_hud("stage: …and back once the form is shut", stage.showing_id() == showing and not stage.is_suspended())
	h._hud.close_knowledge_panel()
	await h._settle()


## Typing on Trade: the first click after it acts, Tab and Esc keep the focus on the form, a snapshot
## keeps the text, and the page keys stay with the field and under the pause menu.
func _typing() -> void:
	var trades: Array[Dictionary] = []
	var hear := func(payload: Dictionary) -> void: trades.append(payload)
	h._hud.send_trade_expedition_requested.connect(hear)
	await _open("trade")
	h._hud._bandpanel._set_trade_destination(int(_trade._neighbour_band()["band_id"]))
	h._hud._bandpanel.form_step_workers(PICKED_HANDS)
	await h._settle()

	var field := await _type(TYPED)
	await _click(_presses(HudWidgets.CARGO_CONTROL_META).filter(func(button: Button) -> bool:
		return String(button.get_meta(HudWidgets.CARGO_CONTROL_META)) == HudWidgets.CARGO_CONTROL_MAX)[0])
	var held := _amount()
	h._assert_hud("typed: a click on All acts the first time (%s)" % held, held > TYPED.to_float())

	await _type(TYPED)
	await _click(_forms().view.find_child("kit_next", true, false) as Button
		if _forms().view.find_child("kit_next", true, false) != null
		else _forms().view.find_child("mode_next", true, false) as Button)
	h._assert_hud("typed: a click on a spinner takes the amount and steps (%s, %s)" % [_amount(),
		Readout.form_chosen(h, "mode")], is_equal_approx(_amount(), TYPED.to_float())
		and Readout.form_chosen(h, "mode") != HudDealingsVocab.TRADE_MODE_GIFT)
	h._hud._bandpanel.form_set_mode(HudDealingsVocab.TRADE_MODE_GIFT)
	await h._settle()

	field = await _type(TYPED_NEXT)
	await _key(KEY_TAB)
	var after := _focused()
	h._assert_hud("typed: Tab takes the amount and moves to the next press (%s, %s)" % [_amount(),
		after.name if after != null else &""], is_equal_approx(_amount(), TYPED_NEXT.to_float())
		and after != null and not (after is LineEdit))

	await _type(TYPED)
	await _key(KEY_ESCAPE)
	after = _focused()
	h._assert_hud("typed: Esc puts the amount back and focus on its row (%s, %s)" % [_amount(),
		after.name if after != null else &""], is_equal_approx(_amount(), TYPED_NEXT.to_float())
		and after is Button)

	field = await _type(TYPED)
	await _snapshot(MANY_HANDS)
	var now := h.get_viewport().gui_get_focus_owner() as LineEdit
	h._assert_hud("typed: a snapshot keeps the typed text (%s)" % (now.text if now != null else "no field"),
		now != null and now != field and now.text == TYPED)

	# The go button, clicked with the amount still in the field.
	await _click(_forms().view.find_child("Go", true, false) as Button)
	var shipped := String(h.MAIN_SCRIPT.format_send_trade_expedition(trades[-1]).get("line", "")) \
		if not trades.is_empty() else ""
	h._assert_hud("typed: a click on Send sends the typed amount, first time (%s)" % shipped,
		trades.size() == 1 and shipped.contains(" food %s" % h.MAIN_SCRIPT.cargo_wire_text(
			h.MAIN_SCRIPT.cargo_wire_amount(TYPED.to_float()))))
	await _close()
	h._hud.send_trade_expedition_requested.disconnect(hear)
	await _page_keys()


## An open form lays itself out again when the window or the dock changes under it.
func _room_changes() -> void:
	h._canvas_size = CANVASES[1]
	await h._settle()
	await _open("trade")
	h._hud._bandpanel._set_trade_destination(int(_trade._neighbour_band()["band_id"]))
	await h._settle()
	var wide := _forms().view.size.x
	h._hud.set_reserved_inset(STRIP_ID, SIDE_RIGHT, STRIP_WIDTH)
	await h._settle()
	await h._settle()
	h._assert_hud("room: the open form narrows with its room (%.0f to %.0f)" % [wide, _forms().view.size.x],
		_forms().view.size.x < wide)
	await _assert_stands("room: narrowed")
	h._hud.set_reserved_inset(STRIP_ID, SIDE_RIGHT, 0.0)
	await _close()


func _page_keys() -> void:
	h._canvas_size = CANVASES[0]
	await h._settle()
	await _open("trade")
	h._hud._bandpanel._set_trade_destination(int(_trade._neighbour_band()["band_id"]))
	await h._settle()
	var view := _forms().view
	h._assert_hud("page keys: trade at the small size is two pages (%d)" % view.form_pages(),
		view.form_pages() == 2 and view.pages() == 1)
	await _click(view.find_child("form_page_next", true, false) as Button)
	h._assert_hud("page keys: its lists stand on the second and have pages (%d)" % view.pages(), view.pages() > 1)
	h._hud.set_modal_menu_open(true)
	await _key(KEY_PAGEDOWN)
	h._assert_hud("page keys: under the pause menu they turn nothing", view.page() == 0)
	h._hud.set_modal_menu_open(false)
	await _type(TYPED)
	await _key(KEY_PAGEDOWN)
	h._assert_hud("page keys: a typed field keeps them", view.page() == 0)
	# The pager, with the field still holding the keyboard: the amount is taken once and the page turns.
	await _click(view.find_child(view.turning_list() + "_page_next", true, false) as Button)
	h._assert_hud("page keys: the pager turns the page first time and takes the amount (%d)" % view.page(),
		view.page() == 1 and not (h.get_viewport().gui_get_focus_owner() is LineEdit))
	await _key(KEY_PAGEUP)
	h._assert_hud("page keys: Page Up turns back", view.page() == 0)
	h._assert_hud("page keys: …and the amount held (%s)" % _amount(), is_equal_approx(_amount(), TYPED.to_float()))
	await _close()
	h._canvas_size = CANVASES[1]
	await h._settle()


func _field() -> LineEdit:
	var fields := _forms().view.find_children("*", "LineEdit", true, false)
	for node: Node in fields:
		if not node.is_queued_for_deletion():
			return node as LineEdit
	return null


## The first good's amount, as its field shows it.
func _amount() -> float:
	var field := _field()
	return field.text.to_float() if field != null else -1.0


## Type `text` into the first good's field and leave the keyboard there.
func _type(text: String) -> LineEdit:
	var field := _field()
	field.grab_focus()
	field.text = text
	field.text_changed.emit(text)
	await h._settle()
	return field


## A real left click on `button`'s middle.
func _click(button: Button) -> void:
	var at := button.get_global_rect().get_center()
	var move := InputEventMouseMotion.new()
	move.position = at
	h.get_viewport().push_input(move, true)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.pressed = down
		h.get_viewport().push_input(event, true)
		await h.get_tree().process_frame
	await h._settle()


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
	# The sim's brackets add up to `size`.
	band["children"] = MANY_CHILDREN
	band["elders"] = int(band["size"]) - MANY_HANDS - MANY_CHILDREN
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
