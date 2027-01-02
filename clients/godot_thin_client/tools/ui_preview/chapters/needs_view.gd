extends RefCounted

## **`Needs you`**: the groups, like folded with like, what `Approve all` sends, the promised place, the
## place held while needs come and go, and what is answered.
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS` lists it.

const EXPECTED_CHECKPOINTS := 23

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
	Probe.set_rows(h._hud, Probe.rows(h._hud) + [Fx.question_row()])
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
	Probe.set_rows(h._hud, [Fx.first_danger()] + Probe.rows(h._hud))
	await h._settle()
	h._assert_hud("a need arriving above keeps the shown one shown (%s)" % needs._key,
		needs._key == held and needs.view._chosen == held)
	var after := needs.current()
	Probe.set_rows(h._hud, Probe.rows(h._hud).filter(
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
	needs._promised = was_promised
	h._hud.chief_proposal_requested.disconnect(record)
	h._hud.update_band_alerts([])
	h._hud.update_overlay(42, {})
	await h._settle()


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
