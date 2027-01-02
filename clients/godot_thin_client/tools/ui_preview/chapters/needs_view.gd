extends RefCounted

## **`Needs you`**: the groups, like folded with like, what `Approve all` sends, the promised place, the
## place held while needs come and go, and what is answered.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it.

const EXPECTED_CHECKPOINTS := 34

const Probe := preload("res://tools/ui_preview/needs_probe.gd")
const Fx := preload("res://tools/ui_preview/fixtures_needs.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")
const Parts := preload("res://src/scripts/ui/hud/NeedParts.gd")
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")

const TURN := 50

var h
var _lines: Array = []


func run(harness) -> void:
	h = harness
	var needs := Probe.controller(h._hud)
	var was_promised: Callable = needs._promised
	needs._promised = func(payload: Dictionary, _band: Dictionary) -> String:
		return Fx.PEOPLE if int(payload.get("band_id", -1)) == Fx.PROMISED_BAND else ""
	var record := func(payload: Dictionary) -> void:
		_lines.append(String(MAIN_SCRIPT.format_chief_proposal(payload).get("line", "")))
	h._hud.chief_proposal_requested.connect(record)
	h._hud.clear_selection()
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts(Fx.wards())
	Probe.set_rows(h._hud, Probe.handed_over(h._hud) + [Fx.question_row()])
	await h._settle()
	Probe.open(h._hud)
	await h._settle()
	_groups()
	h._assert_hud("no detail card stands over the view (reading %s)" % str(h._hud._drawer.reading),
		not h._hud.tile_panel.is_visible_in_tree())
	await h._save("needs_view_question")

	Probe.choose(h._hud, Fx.FREE_PART)
	await h._settle()
	await h._save("needs_view_proposals")
	_like_with_like()
	var proposals := _proposals()
	var ids := Fx.approved_ids()
	var wanted := ids.map(func(id: int) -> String: return "approve_proposal 0 %d" % id)
	var all := _button("ApproveAll")
	h._assert_hud("`Approve all` counts every ward but the promised one (%s)" % (all.text if all else "none"),
		all != null and all.text == V.APPROVE_ALL_FORMAT % wanted.size())
	var promised := proposals.offers.filter(func(o: Need.Offer) -> bool: return o.promised == Fx.PEOPLE)
	h._assert_hud("the promised ward stays listed, naming who has the promise",
		promised.size() == 1 and _all_words().contains(V.PROMISED_FORMAT % Fx.PEOPLE))
	if all != null:
		all.pressed.emit()
	await h._settle()
	var sent := _lines.duplicate()
	sent.sort()
	wanted.sort()
	h._assert_hud("…and it sends those command lines and no other, one a band (%s)" % str(sent), sent == wanted)
	h._assert_hud("…after which their buttons are gone and say what was sent",
		_button("ApproveAll") == null and _all_words().contains(V.SENT_APPROVED))
	await h._save("needs_view_approved")
	_lines.clear()
	# The promised one still asks, by its own `Approve`.
	_page_to_promised()
	await h._settle()
	var own := _promised_approve()
	if own != null:
		own.pressed.emit()
	h._assert_hud("the promised ward's own `Approve` sends its line, for the promise gate to ask (%s)" % str(_lines),
		_lines == ["approve_proposal 0 %d" % Fx.PROMISED_BAND])
	h._assert_hud("…and it keeps its buttons until that is answered", _promised_approve() != null)

	# The place is held by key while needs come and go.
	Probe.choose(h._hud, Fx.LOW_PART)
	await h._settle()
	var held := needs._key
	Probe.set_rows(h._hud, [Fx.first_danger()] + Probe.handed_over(h._hud))
	await h._settle()
	h._assert_hud("a need arriving above keeps the shown one shown (%s)" % needs._key,
		needs._key == held and needs.view._chosen == held)
	var after := needs.current()
	Probe.set_rows(h._hud, Probe.handed_over(h._hud).filter(
		func(row: Dictionary) -> bool: return row["kind"] != HudAttentionVocab.ATTENTION_KIND_LOW_MORALE))
	await h._settle()
	var next := needs.current()
	h._assert_hud("when it goes, the one in its place shows, never the first again (%s)"
			% ("none" if next == null else next.title),
		after != null and next != null and next.kind == V.PROPOSALS_KIND)
	h._assert_hud("a question still blocks with the view open, and closing it leaves it blocking",
		Probe.blocks(h._hud))
	Probe.close(h._hud)
	h._assert_hud("…and the orb still reads `Answer`", Probe.blocks(h._hud) and h._hud.turn_orb.word() == V.WORD_ANSWER)

	# Answered ones, with their ways back.
	needs.set_rows([], [Fx.answered()])
	Probe.open(h._hud)
	await h._settle()
	Probe.choose(h._hud, Fx.ANSWERED_PART)
	await h._settle()
	var change := _button("Open")
	h._assert_hud("an answered one stands under `Answered` with `You chose` and `Change`",
		_all_words().contains(V.GROUP_TITLES[V.Group.ANSWERED]) and change != null and change.text == V.CHANGE
		and _all_words().contains("You chose"))
	var changed: Array = []
	var on_change := func(kind: String, subject: int) -> void: changed.append([kind, subject])
	needs.change_requested.connect(on_change)
	await h._save("needs_view_answered")
	if change != null:
		change.pressed.emit()
	h._assert_hud("…and `Change` asks for that choice again (%s)" % str(changed),
		changed == [[HudAttentionVocab.ATTENTION_KIND_DECISION, Fx.SUBJECT]])
	needs.change_requested.disconnect(on_change)

	needs.set_rows([], [])
	Probe.open(h._hud)
	await h._settle()
	h._assert_hud("with nothing at all it says so", _all_words().contains(V.NOTHING))
	Probe.close(h._hud)
	await _places_and_counts()
	await _answered_question()
	await _turn_arrives_while_open()
	needs._promised = was_promised
	h._hud.chief_proposal_requested.disconnect(record)
	h._hud.update_band_alerts([])
	h._hud.update_overlay(42, {})
	await h._settle()


## Bands with an offer to cultivate, each a different patch, and one with free hands and no offer.
func _patch_wards(offering: int, bare: int) -> Array:
	var bands: Array = Fx.wards().slice(0, offering + bare)
	for i in bands.size():
		var band: Dictionary = bands[i]
		band["idle_workers"] = Fx.IDLE
		band["morale"] = 0.9
		band["output_multiplier"] = 1.0
		band["last_emigrated"] = 0
		var at := Vector2i(int(band["current_x"]) + 2, int(band["current_y"]))
		band["chief_proposals"] = [] if i >= offering else [{"build_key": "cultivate@%d,%d" % [at.x, at.y],
			"rung": "plant:tended", "branch": "plant", "verb": "cultivate", "idle": Fx.IDLE,
			"phrase": "cultivate the patch at (%d, %d)" % [at.x, at.y], "has_tile": true, "tile_x": at.x,
			"tile_y": at.y, "food_saved": 0.4, "idle_turns": 2, "escalation": 0, "keep_raises": [],
			"text": "117 idle hands · Orrin proposes: cultivate the patch at (%d, %d)" % [at.x, at.y]}]
	return bands


func _places_and_counts() -> void:
	var needs := Probe.controller(h._hud)
	h._hud.update_band_alerts(_patch_wards(2, 1))
	Probe.open(h._hud)
	await h._settle()
	var need := _proposals()
	var total := str(3 * Fx.IDLE)
	h._assert_hud("every free hand is one line, the band with no offer in it (%s)"
			% str(needs.needs().map(func(n: Need) -> String: return n.title)),
		need != null and need.title == V.HANDS_FREE_FORMAT % [total, 3, V.WARDS]
		and needs.needs().filter(func(n: Need) -> bool: return n.title.contains("free")).size() == 1
		and need.members.size() == 1)
	Probe.choose(h._hud, Fx.FREE_PART)
	await h._settle()
	await h._save("needs_view_places")
	var words := _all_words()
	h._assert_hud("a group is named for what is alike, and no coordinate is read (%s)" % words,
		words.contains("Cultivate a patch") and words.contains(V.LIKE_COUNT_FORMAT % [2, V.WARDS])
		and not words.contains("(3"))
	var offer: Need.Offer = need.offers[0]
	var place := _button("Place")
	h._assert_hud("each row says its band and how far its patch is, the place whole (%s)"
			% ("none" if place == null else place.text),
		place != null and place.text == HudWorkListVocab.HEXES % [2, "E"]
		and place.size.x >= place.get_combined_minimum_size().x)
	h._assert_hud("the chief's sentence counts the hands the row counts (%s)" % offer.text,
		offer.text.begins_with("%d idle hands" % Fx.IDLE) and not offer.text.contains("("))
	var asked: Array = []
	var on_focus := func(x: int, y: int, _kind: String, _subject: int) -> void: asked.append(Vector2i(x, y))
	needs.focus_requested.connect(on_focus)
	if place != null:
		place.pressed.emit()
	h._assert_hud("…and pressing the place asks the map for it (%s)" % str(asked), asked == [offer.site])
	needs.focus_requested.disconnect(on_focus)

	# The next proposal under a band already answered is a new thing, with its buttons.
	Probe.open(h._hud)
	Probe.choose(h._hud, Fx.FREE_PART)
	await h._settle()
	var approve := _button("Approve")
	if approve != null:
		approve.pressed.emit()
	await h._settle()
	var bands := _patch_wards(2, 1)
	(bands[0]["chief_proposals"][0] as Dictionary)["build_key"] = "sow@40,20"
	h._hud.update_band_alerts(bands)
	await h._settle()
	var next: Array = _proposals().offers.filter(func(o: Need.Offer) -> bool: return o.band_id == Fx.FIRST_BAND)
	h._assert_hud("a new proposal is not read as approved (%s)" % str(needs._sent),
		next.size() == 1 and not needs._sent.has((next[0] as Need.Offer).sent_key()))

	# One band: the same words on the orb, its name once.
	var one := _patch_wards(0, 1)
	h._hud.update_band_alerts(one)
	await h._settle()
	var titles: Array = needs.needs().map(func(n: Need) -> String: return n.title)
	h._assert_hud("one band's free hands name it (%s)" % str(titles),
		titles.has(V.HANDS_FREE_IN_FORMAT % [str(Fx.IDLE), Fx.NAMES[0]]))

	# Asks for goods a long way off stand in one line, last of what can wait.
	var ask := func(owner: int, later: bool) -> Dictionary:
		return {"kind": HudStoresVocab.KIND_ASK, "label": "%s is short of 2 hoes" % Fx.NAMES[owner],
			"detail": "Hoes run out in 40 turns", "severity": HudAttentionVocab.ATTENTION_SEVERITY_WARN,
			"owner": Fx.FIRST_ENTITY + owner, "x": -1, "y": -1,
			HudStoresVocab.ORB_SUPPLY_KEY: {HudStoresVocab.ORB_LATER_KEY: later, "goods": [], "actions": [
				{"label": HudStoresVocab.ORB_NOT_NOW_BUTTON, "payload": {"action": "not_now", "band_id": owner}}]}}
	needs.set_rows([ask.call(0, true), ask.call(1, true), ask.call(2, false)], [])
	Probe.open(h._hud)
	await h._settle()
	var shown := needs.needs()
	h._assert_hud("two far asks are one line, last (%s)" % str(shown.map(func(n: Need) -> String: return n.title)),
		shown.size() == 2 and shown.back().title == V.LATER_FORMAT % [2, V.BANDS])
	Probe.choose(h._hud, "want goods later")
	await h._settle()
	var pressed: Array = []
	var on_supply := func(payload: Dictionary) -> void: pressed.append(int(payload["band_id"]))
	needs.supply_requested.connect(on_supply)
	var buttons := Probe.view(h._hud).find_children("Supply_not_now", "Button", true, false)
	for button: Button in buttons:
		button.pressed.emit()
	h._assert_hud("…and each is still answered from it (%s)" % str(pressed), pressed == [0, 1])
	needs.supply_requested.disconnect(on_supply)

	# The need panel's arrows are as wide a press as the orb's.
	h._hud.update_band_alerts(Fx.wards())
	Probe.close(h._hud)
	needs.step(1)
	await h._settle()
	needs.panel.show_need(needs.current(), 0, {}, "2 of 3", "")
	var arrows := needs.panel.find_children("*Prev", "Button", true, false) \
		+ needs.panel.find_children("*Next", "Button", true, false)
	h._assert_hud("the panel's arrows are a whole press area (%d: %s)"
			% [arrows.size(), str(arrows.map(func(a: Button) -> float: return a.size.x))],
		not arrows.is_empty() and arrows.all(
			func(a: Button) -> bool: return a.get_combined_minimum_size().x >= LookStyle.HIT_HEIGHT))
	needs.close_panel()


## The answered question reads as the question with the answer under it, and `Change` then putting it down
## comes back to the list.
func _answered_question() -> void:
	var needs := Probe.controller(h._hud)
	var turnorb: TurnOrbController = h._hud.turn_orb_controller()
	var held: Array = turnorb._pending_forks
	turnorb._pending_forks = [{"beat_id": "asked", "answered_choice": "trail",
		"narration": [{"text": "Who keeps the seed?"}],
		"choices": [{"choice_id": "trail", "label": [{"text": "The elders"}]}]}]
	var answered: Array = turnorb._answered_rows()
	h._assert_hud("an answered question shows the question, then the answer (%s)" % str(answered),
		not answered.is_empty() and String(answered[0]["label"]) == "Who keeps the seed?"
		and String(answered[0]["detail"]) == "The elders")
	needs.set_rows([], answered)
	Probe.open(h._hud)
	await h._settle()
	Probe.choose(h._hud, "Who keeps")
	await h._settle()
	var change := _button("Open")
	if change != null:
		change.pressed.emit()
	await h._settle()
	var asked: bool = h._hud._stage.showing_id() == HudStageVocab.ID_FORK
	h._hud._stage.not_now(HudStageVocab.ID_FORK)
	for _i in 3:
		await h._settle()
	h._assert_hud("`Change`, then putting the question down, comes back to `Needs you` (asked %s)" % asked,
		asked and needs.is_view_open())
	turnorb._pending_forks = held
	Probe.close(h._hud)


## A turn that arrives while a big view is open is drawn into it.
func _turn_arrives_while_open() -> void:
	var needs := Probe.controller(h._hud)
	h._hud.update_overlay(TURN, {})
	h._hud.update_band_alerts(Fx.wards())
	Probe.open(h._hud)
	await h._settle()
	Probe.choose(h._hud, Fx.FREE_PART)
	await h._settle()
	var bands := Fx.wards()
	bands[0]["name"] = "Newcome"
	h._hud.update_overlay(TURN + 1, {})
	h._hud.update_band_alerts(bands)
	await h._settle()
	h._assert_hud("`Needs you` redraws with the new turn, in place",
		needs.is_view_open() and _all_words().contains(V.TURN % (TURN + 1)) and _all_words().contains("Newcome"))
	Probe.close(h._hud)


func _groups() -> void:
	var titles: Array = []
	for need in Probe.controller(h._hud).needs():
		if not titles.has(need.group):
			titles.append(need.group)
	h._assert_hud("the view runs question, danger, then what can wait (%s)" % str(titles),
		titles == [V.Group.BLOCKING, V.Group.DANGER, V.Group.WHEN_YOU_LIKE])
	h._assert_hud("nine wards' proposals are one need, saying their free hands",
		_proposals() != null and _proposals().offers.size() == Fx.PROPOSING
			and _proposals().title == V.HANDS_FREE_FORMAT % [str(Fx.PROPOSING * Fx.IDLE), Fx.PROPOSING, V.WARDS])
	h._assert_hud("the low wards are one danger need",
		Probe.controller(h._hud).needs().filter(func(n: Need) -> bool:
			return n.kind == HudAttentionVocab.ATTENTION_KIND_LOW_MORALE and n.members.size() == Fx.LOW).size() == 1)


func _proposals() -> Need:
	for need in Probe.controller(h._hud).needs():
		if need.kind == V.PROPOSALS_KIND:
			return need
	return null


func _like_with_like() -> void:
	var need := _proposals()
	var alike := preload("res://src/scripts/ui/hud/NeedsModel.gd").alike(need)
	h._assert_hud("they fold by what is proposed, not by its sentence (%s)"
			% str(alike.map(func(a: Array) -> String: return "%s x%d" % [a[0].title, a.size()])),
		alike.size() == 2 and alike[0].size() == Fx.SOWING and alike[1].size() == Fx.PROPOSING - Fx.SOWING)
	h._assert_hud("each kind has its head", _all_words().contains(Fx.SOW_PHRASE))
	var some := _button("ApproveSome")
	h._assert_hud("…and its own `Approve N`, the promised ward not counted",
		some != null and some.text == V.APPROVE_SOME_FORMAT % (Fx.SOWING - 1))


func _all_words() -> String:
	return Probe.words(Probe.view(h._hud))


func _button(node_name: String) -> Button:
	var found := Probe.view(h._hud).find_children(node_name, "Button", true, false)
	return null if found.is_empty() else found[0] as Button


## Turn the detail's pages to the promised ward.
func _page_to_promised() -> void:
	var view := Probe.view(h._hud)
	for page in view.detail_pages():
		view.detail_paged.emit(page)
		if _all_words().contains(V.PROMISED_FORMAT % Fx.PEOPLE):
			return


func _promised_approve() -> Button:
	for label: Node in Probe.view(h._hud).find_children("*", "Label", true, false):
		if (label as Label).text == V.PROMISED_FORMAT % Fx.PEOPLE:
			var found := label.get_parent().find_children("Approve", "Button", true, false)
			return null if found.is_empty() else found[0] as Button
	return null
