extends RefCounted

## **One need in the bottom panel**: the arrows, a proposal, a trouble and its link, a folded one, and
## land let go sent to the band that owns it. Then both surfaces at three sizes.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it.

const FixturesBase := preload("res://tools/ui_preview/fixtures_base.gd")
const EXPECTED_CHECKPOINTS := 52

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const Fx := preload("res://tools/ui_preview/fixtures_needs.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 60
const SIZES := [Vector2i(1280, 800), Vector2i(1920, 1080), Vector2i(3840, 1050)]
const KEPT_AT := Vector2i(33, 22)
const BANNED := ["worker", "crew", "tile", "/turn"]
## Nothing a player reads is set smaller than this.
const LEAST_FONT := 18

var h
var _lines: Array = []


func run(harness) -> void:
	h = harness
	var needs := Probe.controller(h._hud)
	var home: Vector2i = h._canvas_size
	var record := func(payload: Dictionary) -> void:
		_lines.append(String(MAIN_SCRIPT.format_chief_proposal(payload).get("line", "")))
	h._hud.chief_proposal_requested.connect(record)
	h._hud.clear_selection()
	h._hud.update_overlay(TURN, {})
	var bands := Fx.wards()
	h._hud.update_band_alerts(bands)
	var rows: Array = [Fx.first_danger()] + Probe.handed_over(h._hud) + [_kept_row()]
	needs.reset()
	Probe.set_rows(h._hud, rows)
	await h._settle()
	var orb = h._hud.turn_orb
	var first := needs.current()
	h._assert_hud("beside the orb: the first need and `1 of %d`" % Probe.controller(h._hud).Model.open(needs.needs()).size(),
		first != null and orb.line_button().text == first.title
		and _orb_step().text.begins_with("need 1 of "))

	(orb.find_child("NeedNext", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("the first arrow press shows the one already named, in the bottom panel",
		needs.is_panel_open() and needs.current().key == first.key and _panel_words().contains(first.title))
	h._assert_hud("…its trouble, how long, and one link",
		_panel_words().contains(first.detail) and _panel_button("Open") != null)
	await h._save("need_panel_danger")
	(orb.find_child("NeedNext", true, false) as Button).pressed.emit()
	await h._settle()
	h._assert_hud("the next press moves on (%s)" % needs.current().title, needs.current().key != first.key)

	_show(V.PROPOSALS_KIND)
	await h._settle()
	var shown := needs.panel.content().find_children("*Offer*", "", true, false)
	h._assert_hud("proposals stand as a row of bands, each with its free hands (%d)" % shown.size(),
		shown.size() > 1 and _panel_words().contains(V.NAMED_FREE_FORMAT % [Fx.NAMES[0], str(Fx.IDLE)]))
	h._assert_hud("…the proposal's short title and its gain, `Approve` and `Not now`",
		_panel_words().contains(Fx.SOW_PHRASE) and _panel_words().contains("+0.4 food")
		and _panel_button("Approve") != null and _panel_button("NotNow") != null)
	h._assert_hud("…and pages for the rest", _panel_button("PageNext") != null)
	await h._save("need_panel_proposals")
	_panel_button("Approve").pressed.emit()
	await h._settle()
	h._assert_hud("`Approve` there sends the one line (%s)" % str(_lines),
		_lines == ["approve_proposal 0 %d" % Fx.FIRST_BAND])
	h._assert_hud("…and that band keeps no second button",
		_panel_words().contains(V.SENT_APPROVED)
		and needs.panel.content().find_children("*Offer*", "", true, false)[0].find_child("NotNow", true, false) == null)

	_show(HudAttentionVocab.ATTENTION_KIND_LOW_MORALE)
	await h._settle()
	h._assert_hud("the low wards stand one by one, with output and how many left",
		needs.panel.content().find_children("*Member*", "", true, false).size() == Fx.LOW
		and _panel_words().contains(V.LOW_MORALE_DETAIL_FORMAT % 50)
		and _panel_words().contains(V.LEFT_FORMAT % "2"))
	await h._save("need_panel_low_morale")

	_show(HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG)
	await h._settle()
	var kept := needs.current()
	h._assert_hud("ground let go belongs to the band with hands on it (%d)" % kept.owner,
		kept.to_owner and kept.owner == Fx.FIRST_ENTITY)
	var band_panel: BandCityPanel = h.BAND_CITY_PANEL_SCENE.instantiate()
	h.add_child(band_panel)
	await h.get_tree().process_frame
	h._hud.set_band_city_panel(band_panel)
	var wanted: Array = []
	var on_wanted := func(entity: int, place: String) -> void: wanted.append([entity, place])
	h._hud._bandpanel.work_wanted.connect(on_wanted)
	_panel_button("Open").pressed.emit()
	await h._settle()
	var place := "%s%s:%d,%d" % [BandPanelController.WANT_PLACE, SourceForecast.LABOR_KIND_FORAGE, KEPT_AT.x, KEPT_AT.y]
	h._assert_hud("…and its link opens that band's Work page at the place (%s)" % str(wanted),
		wanted == [[Fx.FIRST_ENTITY, place]] and band_panel._active_tab == BandCityPanel.ZONE_WORK)
	h._hud._bandpanel.work_wanted.disconnect(on_wanted)
	h._hud.set_band_city_panel(null)
	band_panel.queue_free()
	await h._settle()
	h._assert_hud("…closing the need", not needs.is_panel_open())
	h._hud.clear_selection()

	for size: Vector2i in SIZES:
		h._canvas_size = size
		await h._ensure_canvas()
		h._hud.clear_selection()
		var rest := Probe.handed_over(h._hud).filter(_is_other_row)
		Probe.set_rows(h._hud, [Fx.question_row(), Fx.first_danger()] + rest)
		_show(V.PROPOSALS_KIND)
		await h._settle()
		var arrows_here: bool = needs.panel.content().find_child("NeedNext", true, false) != null
		var ultrawide := float(size.x) / size.y >= V.ULTRAWIDE_ASPECT
		h._assert_hud("%s — the arrows stand %s" % [size, "in the panel" if ultrawide else "by the orb"],
			arrows_here == ultrawide and orb.find_child("NeedPager", true, false).visible != ultrawide)
		_check_drawn(size, needs.panel)
		await h._save("need_panel_%dx%d" % [size.x, size.y])
		# A card the player has open goes under the view.
		h._show_tile(FixturesBase.food_tile_fixture())
		h._hud._landpanel.set_card_open(true)
		await h._settle()
		h._assert_hud("%s — the card is open to start with" % size, h._hud.tile_panel.is_visible_in_tree())
		Probe.open(h._hud)
		await h._settle()
		Probe.choose(h._hud, Fx.FREE_PART)
		await h._settle()
		_check_drawn(size, needs.view)
		h._assert_hud("%s — no detail card stands over the view" % size,
			not h._hud.tile_panel.is_visible_in_tree())
		h._hud._landpanel.set_card_open(false)
		await h._save("need_view_%dx%d" % [size.x, size.y])
		Probe.close(h._hud)
		await h._settle()
		await _check_compact(size)
	h._canvas_size = home
	await h._ensure_canvas()
	h._hud.chief_proposal_requested.disconnect(record)
	Probe.set_rows(h._hud, [])
	h._hud.update_band_alerts([])
	h._hud.update_overlay(42, {})
	await h._settle()


## Beside another subject's panel the line is one line over the orb: the sentence where it clears the panel,
## the short words where the panel stands there, and never cut.
func _check_compact(size: Vector2i) -> void:
	var orb = h._hud.turn_orb
	var held := Probe.handed_over(h._hud).duplicate()
	Probe.set_rows(h._hud, [Fx.question_row()])
	h._show_tile(FixturesBase.food_tile_fixture())
	await h._settle()
	await h._settle()
	var line: Button = orb.line_button()
	var panel: Rect2 = h._hud._layout.rect(ScreenLayout.PANEL)
	var rect := line.get_global_rect()
	var font := line.get_theme_font("font")
	var one := font.get_height(LookStyle.NAME_SIZE)
	var whole := String(Fx.question_row()["label"])
	var brief := V.short_words(HudAttentionVocab.ATTENTION_KIND_DECISION)
	h._assert_hud("%s — beside a panel the line is one line ending at the orb, over no panel unless short (%s, %s)"
		% [size, line.text, str(rect)], line.visible and line.autowrap_mode == TextServer.AUTOWRAP_OFF
		and rect.size.y < one * 3.0 and is_equal_approx(rect.end.x, orb.orb_rect().end.x)
		and (line.text == brief or (line.text == whole and rect.position.x >= panel.end.x)))
	await h._save("need_orb_compact_%dx%d" % [size.x, size.y])
	orb.set_panel_edge(orb.orb_rect().position.x)
	orb.show_need(whole, brief, false, 0, 1)
	await h._settle()
	h._assert_hud("%s — where a panel stands there it says its short words (%s)" % [size, line.text],
		line.text == brief and line.get_global_rect().size.x <= orb.ORB_SIZE + 1.0)
	await h._save("need_orb_short_%dx%d" % [size.x, size.y])
	orb.set_panel_edge(0.0)
	orb.show_need(whole, brief, false, 0, 1)
	await h._settle()
	h._assert_hud("%s — with room it says the whole sentence, as far left as it needs (%s)" % [size, line.text],
		line.text == whole and line.get_global_rect().size.x >=
			font.get_string_size(line.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x)
	var wide: Array = []
	var short: Array = V.SHORT_WORDS.values() + [V.SHORT_WAITING, V.SHORT_NEED, V.SHORT_FIGHT, V.SHORT_OTHERS,
		V.SHORT_NOT_SENT]
	for words: String in short:
		if font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1.0, LookStyle.NAME_SIZE).x > orb.ORB_SIZE \
				or words.contains("…"):
			wide.append(words)
	h._assert_hud("%s — every short form is whole and no wider than the orb (%s)" % [size, str(wide)],
		wide.is_empty())
	h._hud.clear_selection()
	Probe.set_rows(h._hud, held)
	await h._settle()


## A tended patch going back, worked by the first ward's neighbour.
func _kept_row() -> Dictionary:
	return {"kind": HudAttentionVocab.ATTENTION_KIND_UNDER_KEPT_RUNG, "label": "Tended Patch going wild",
		"detail": "2 turns", "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN, "x": KEPT_AT.x,
		"y": KEPT_AT.y, "owner": Fx.FIRST_ENTITY}


## Not the question, and not the starving row added ahead of the others.
func _is_other_row(row: Dictionary) -> bool:
	return row["kind"] != HudAttentionVocab.ATTENTION_KIND_DECISION and row["label"] != Fx.first_danger()["label"]


func _show(kind: String) -> void:
	var needs := Probe.controller(h._hud)
	var open: Array = needs.Model.open(needs.needs())
	for index in open.size():
		if open[index].kind == kind:
			needs._key = open[index].key
			needs._index = index
			needs._panel_page = 0
			needs._draw_orb()
			needs.show_panel()
			return
	h._assert_hud("there is a %s need to show" % kind, false)


func _orb_step() -> Button:
	return h._hud.turn_orb.find_child("NeedStep", true, false) as Button


func _panel_words() -> String:
	return Probe.words(Probe.controller(h._hud).panel)


func _panel_button(node_name: String) -> Button:
	var found := Probe.controller(h._hud).panel.find_children(node_name, "Button", true, false)
	return null if found.is_empty() else found[0] as Button


## Inside the canvas, nothing under 18 px, and none of the retired words.
func _check_drawn(size: Vector2i, root: Control) -> void:
	var outside: Array[String] = []
	var small: Array[String] = []
	var canvas := root.get_viewport_rect().grow(1.0)
	for node: Node in root.find_children("*", "", true, false):
		if not (node is Label or node is Button) or not (node as Control).is_visible_in_tree():
			continue
		var control := node as Control
		if not canvas.encloses(control.get_global_rect()):
			outside.append(String(control.get("text")))
		if control.get_theme_font_size("font_size") < LEAST_FONT:
			small.append(String(control.get("text")))
	var words := Probe.words(root).to_lower()
	var banned := BANNED.filter(func(word: String) -> bool: return words.contains(word))
	h._assert_hud("%s %s — all inside the screen, none under %d px, no retired word (%s %s %s)"
		% [size, root.name, LEAST_FONT, str(outside), str(small), str(banned)],
		outside.is_empty() and small.is_empty() and banned.is_empty())
