class_name WarnOffCard
extends RefCounted

## **THE TILE CARD'S WARN-OFF LINES** (issue #844): one line per other people on the selected source, on the
## LAND drawer and the herd drawer. All-`static`. `lines_for` is PURE data (the first match wins, so a source
## says ONE thing about each people); `build` turns it into a `VBoxContainer` of real controls. A unit
## command never lives here: `Order of battle →` and `Send soldiers…` OPEN the order of battle, which owns them.

const ACTION_OOB := "oob"
const ACTION_SEND := "send"
const ACTION_DEMAND := "demand"
const ACTION_STAY := "stay"


## `ctx`: `{us, warn: WarnOffState, dealings: Array, turn: int, our_band: int, send_block: Callable}`
## (`our_band` = a band of ours that works the source, -1 when none; `send_block(source, people) -> String` is why
## Send soldiers… cannot go now, `""` when it can). Returns
## `[{faction, text, danger: bool, links: [{text, tip, action, payload, disabled?}]}]`.
static func lines_for(source: Dictionary, ctx: Dictionary) -> Array:
	var out: Array = []
	if int(source.get("kind", HudWarnVocab.SOURCE_NONE)) == HudWarnVocab.SOURCE_NONE:
		return out
	var warn: WarnOffState = ctx["warn"]
	var us: int = int(ctx["us"])
	var peoples: Array[int] = []
	for row in warn.workings_on(source):
		_note(peoples, int(row.get("faction", -1)), us)
	for row in warn.rows("held_sources"):
		if WarnOffState.same_source(row.get("source", {}), source):
			_note(peoples, int(row.get("holder", -1)) if int(row.get("against", -1)) == us else int(row.get("against", -1)), us)
	for row in warn.rows("stay_contracts"):
		if WarnOffState.same_source(row.get("source", {}), source):
			_note(peoples, int(row.get("payer", -1)) if int(row.get("demander", -1)) == us else int(row.get("demander", -1)), us)
	for row in warn.rows("leave_promises"):
		if WarnOffState.same_source(row.get("source", {}), source):
			_note(peoples, int(row.get("to", -1)) if int(row.get("promiser", -1)) == us else int(row.get("promiser", -1)), us)
	for dealing in ctx.get("dealings", []):
		if dealing is Dictionary and WarnOffState.same_source(dealing.get("source", {}), source):
			var other := int(dealing.get("receiver_faction", -1)) if int(dealing.get("sender_faction", -1)) == us else int(dealing.get("sender_faction", -1))
			_note(peoples, other, us)
	peoples.sort()
	for people in peoples:
		var line := _line_for(source, people, ctx)
		if not line.is_empty():
			out.append(line)
	return out


static func _note(peoples: Array[int], faction: int, us: int) -> void:
	if faction >= 0 and faction != us and not peoples.has(faction):
		peoples.append(faction)


static func _line_for(source: Dictionary, them: int, ctx: Dictionary) -> Dictionary:
	var warn: WarnOffState = ctx["warn"]
	var us: int = int(ctx["us"])
	var name := FactionMark.faction_name(them)
	var payload := {"source": source, "faction": them}
	var blocked := String(ctx["send_block"].call(source, them)) if ctx.get("send_block") is Callable \
		and (ctx["send_block"] as Callable).is_valid() else ""
	var send_link := {"text": HudWarnVocab.LINK_SEND_SOLDIERS,
		"tip": blocked if blocked != "" else HudWarnVocab.TIP_SEND_SOLDIERS,
		"action": ACTION_SEND, "payload": payload, "disabled": blocked != ""}
	var ours := warn.hold_on(source, us, them)
	if not ours.is_empty():
		return _line(them, HudWarnVocab.LINE_HOLD_OURS, false, [{"text": HudWarnVocab.LINK_ORDER_OF_BATTLE,
			"tip": HudWarnVocab.TIP_ORDER_OF_BATTLE, "action": ACTION_OOB, "payload": {"unit": int(ours.get("unit", 0))}}])
	if not warn.hold_on(source, them, us).is_empty():
		return _line(them, HudWarnVocab.LINE_HOLD_THEIRS_FORMAT % name, true, [])
	var contract := warn.contract_on(source, us, them)
	if not contract.is_empty():
		var left := HudWarnVocab.PAYMENT_ON_ITS_WAY
		if String(contract.get("state", "")) == HudWarnVocab.CONTRACT_RUNNING:
			left = HudWarnVocab.turns_left_words(maxi(0, int(contract.get("ends_turn", 0)) - int(ctx.get("turn", 0))))
		if int(contract.get("payer", -1)) == them:
			return _line(them, HudWarnVocab.LINE_THEY_PAY_FORMAT % [name, left], false, [send_link])
		return _line(them, HudWarnVocab.LINE_WE_PAY_FORMAT % [name, left], false, [])
	if not warn.promise_on(source, us, them).is_empty():
		return _line(them, HudWarnVocab.LINE_PROMISED_FORMAT % name, false, [])
	var works := false
	for row in warn.workings_on(source):
		works = works or int(row.get("faction", -1)) == them
	for dealing in ctx.get("dealings", []):
		if not (dealing is Dictionary) or int(dealing.get("sender_faction", -1)) != us \
				or int(dealing.get("receiver_faction", -1)) != them \
				or not WarnOffState.same_source(dealing.get("source", {}), source):
			continue
		if String(dealing.get("kind", "")) == HudWarnVocab.KIND_DEMAND:
			return _line(them, HudWarnVocab.LINE_DEMAND_WAITING_FORMAT % name, false, [])
		if String(dealing.get("kind", "")) == HudWarnVocab.KIND_STAY_OFFER:
			return _line(them, HudWarnVocab.LINE_OFFER_WAITING_FORMAT % name, false, [])
	if not works:
		return {}
	var here := HudWarnVocab.LINE_WORK_HERE_FORMAT % name
	if warn.refused_demand(source, us, them) or warn.is_hostile(them):
		return _line(them, here, false, [send_link])
	var links: Array = [{"text": HudWarnVocab.LINK_TELL_LEAVE, "tip": HudWarnVocab.TIP_TELL_LEAVE,
		"action": ACTION_DEMAND, "payload": payload}]
	if int(ctx.get("our_band", -1)) >= 0:
		links.append({"text": HudWarnVocab.LINK_PAY_TO_STAY, "tip": HudWarnVocab.TIP_PAY_TO_STAY,
			"action": ACTION_STAY, "payload": payload})
	return _line(them, here, false, links)


static func _line(faction: int, text: String, danger: bool, links: Array) -> Dictionary:
	return {"faction": faction, "text": text, "danger": danger, "links": links}


## The lines as controls in a `VBoxContainer` named `HudWarnVocab.CARD_NAME`; `on_action(action, payload)`.
static func build(lines: Array, on_action: Callable) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = HudWarnVocab.CARD_NAME
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", HudWarnVocab.CARD_SEPARATION)
	for line in lines:
		var row := HFlowContainer.new()
		row.name = "%s%d" % [HudWarnVocab.LINE_NAME_PREFIX, int(line["faction"])]
		var label := Label.new()
		label.text = String(line["text"])
		label.add_theme_font_size_override("font_size", HudWarnVocab.CARD_LINE_FONT_SIZE)
		label.add_theme_color_override("font_color", HudStyle.DANGER if bool(line["danger"]) else HudStyle.INK)
		label.tooltip_text = String(line["text"])
		label.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(label)
		for link in line["links"]:
			var button := HudWidgets.build_inline_link(String(link["text"]), HudStyle.SIGNAL,
				func() -> void: on_action.call(String(link["action"]), link["payload"]))
			button.tooltip_text = String(link["tip"])
			# At the line's own size: a link smaller than the sentence it sits on reads as fine print, not the thing to press.
			button.add_theme_font_size_override("font_size", HudWarnVocab.CARD_LINE_FONT_SIZE)
			if bool(link.get("disabled", false)):
				button.disabled = true
				button.add_theme_color_override("font_disabled_color", HudStyle.INK_FAINT)
			button.name = "Link_%s" % String(link["action"])
			row.add_child(button)
		box.add_child(row)
	return box
