class_name PeoplesDiplomacy
extends RefCounted

## **THE PEOPLES TAB'S DIPLOMACY BLOCK** (early diplomacy C2, issue #233, `docs/plan_early_diplomacy.md` §3):
## one block per OTHER PEOPLE the client holds any published fact about, above the ties list in the
## Peoples tab and its wide-shell section. All-`static`, stateless -- the roster idiom
## (`ConnectionsRoster`, `DealingsRoster`): the model is a parameter, the actions are Callables.
##
## A block is two or three lines and an action strip:
##   * line 1 `Brackfolk ……… They: friendly · We: wary` -- the people's name, then what THEY think of us
##     (the last report, never live) and what WE think of them (live). Each is a word cut from the
##     PUBLISHED cuts (`goodwill.cuts`), so the client never restates a threshold; the numbers and their
##     reasons ride the hover. **A people with no row has no word** -- never a default neutral, which
##     would state an opinion nobody reported;
##   * line 2 (only where the sim published a word) `Their word: trusted    Our word: doubted`, two columns -- whether
##     promises were kept (#1062), a record apart from goodwill. Their word is the `own` row's (can we
##     trust them), ours the `known` row's (do they trust us), each cut from the published `word_*` cuts.
##     A missing row or cuts gives no cell, and no cells no line; the reasons ride the hover;
##   * line 3 the treaty in force in words, or `No treaty`;
##   * the strip `Propose a treaty · End treaty · Welcome`.
## Every line is one line, clipped with an ellipsis, so no line can wrap into another; the hover
## carries the whole sentence.
##
## **WHO IS LISTED** is `HudBandLaborState.known_peoples`: every faction named by a goodwill row, a
## treaty, a standing link or a dealing, plus the hospitality overrides, the foreign bands in sight and the
## peoples of the bands a live tie remembers. A
## people the wire has never mentioned is not a row (there is nothing to say about it).
##
## **THE HOSPITALITY STATE IS THE SIM'S, NEVER GUESSED**: the override row if one exists, else the general
## `hospitality`; an hospitality TERM of a treaty in force wins over both (the server's own rule), and
## the hover says which of the three is speaking.

## **WHO THE BLOCK IS DRAWN FOR.** `MODE_FULL` is the tribe or city page's: every line and the whole strip. `MODE_READ_ONLY` is a band
## page of a people with a tribe: the name, goodwill, words, the hostile line and a treaty line only where one is in force. A band
## page of a people with NO tribe is `MODE_NO_TRIBE`: the same, and the strip without `Propose a treaty`, since it has no other page
## to press it on: `Offer peace…` under a hostile people, `End treaty` where one still stands from when it had a tribe, and `Welcome`.
const MODE_FULL := "full"
const MODE_READ_ONLY := "read_only"
const MODE_NO_TRIBE := "no_tribe"

## The block's people, ascending: the model's known peoples plus the policy's overrides and the visible
## foreign bands.
static func people(band_labor: HudBandLaborState, policy: Dictionary) -> Array[int]:
	var extra: Array = band_labor.foreign_factions()
	extra.append_array(band_labor.remembered_factions())
	for override_variant in Array(policy.get("hospitality_overrides", [])):
		if override_variant is Dictionary:
			extra.append(int((override_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)))
	return band_labor.known_peoples(extra)

## What the block is built from, so a refresh that changes none of it touches nothing.
static func signature(band_labor: HudBandLaborState, policy: Dictionary) -> Array:
	return [band_labor.goodwill(), band_labor.treaties(), band_labor.connections(), band_labor.warn_off().section(), band_labor.dealings(), band_labor.world_herds(),
		band_labor.current_player_bands(), policy.get("hospitality", true),
		policy.get("hospitality_overrides", []), band_labor.foreign_factions(), band_labor.remembered_factions(),
		band_labor.current_turn()]

## `{open, source}` for one people: the effective hospitality state toward it and whose word it is
## (`SOURCE_TREATY` / `SOURCE_OVERRIDE` / `SOURCE_DEFAULT`).
const SOURCE_TREATY := "treaty"
const SOURCE_OVERRIDE := "override"
const SOURCE_DEFAULT := "default"

static func hospitality_state(faction: int, band_labor: HudBandLaborState, policy: Dictionary) -> Dictionary:
	var treaty := band_labor.treaty_with(faction)
	if not treaty.is_empty() and bool(Dictionary(treaty.get("terms", {})).get("hospitality", false)):
		return {"open": true, "source": SOURCE_TREATY}
	for override_variant in Array(policy.get("hospitality_overrides", [])):
		if override_variant is Dictionary \
				and int((override_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)) == faction:
			return {"open": bool((override_variant as Dictionary).get("open", true)),
				"source": SOURCE_OVERRIDE}
	return {"open": bool(policy.get("hospitality", true)), "source": SOURCE_DEFAULT}

## The block, or `null` when there is nobody to list. `actions` maps `HudDealingsVocab.PEOPLE_ACTION_*` to
## a Callable: `propose(faction)`, `end_treaty(faction)`, `hospitality(faction, open)`.
static func build_block(band_labor: HudBandLaborState, policy: Dictionary,
		actions: Dictionary, mode: String = MODE_FULL) -> VBoxContainer:
	var ids := people(band_labor, policy)
	if ids.is_empty():
		return null
	var block := HudWidgets.make_zone_block()
	block.name = HudDealingsVocab.PEOPLES_BLOCK_NAME
	block.add_child(HudWidgets.alloc_section_label(HudDealingsVocab.PEOPLES_SECTION))
	var cuts := band_labor.goodwill_cuts()
	for faction in ids:
		block.add_child(_build_row(faction, band_labor, policy, cuts, actions, mode))
	return block

static func _build_row(faction: int, band_labor: HudBandLaborState, policy: Dictionary, cuts: Dictionary,
		actions: Dictionary, mode: String) -> VBoxContainer:
	var people_name := FactionMark.faction_name(faction)
	var treaty := band_labor.treaty_with(faction)
	var row := VBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", HudDealingsVocab.ROW_LINE_SEPARATION)
	row.set_meta(HudDealingsVocab.PEOPLE_ROW_META, faction)

	var head := HBoxContainer.new()
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_theme_constant_override("separation", HudWorkVocab.ZONE_HEAD_SEPARATION)
	var name_label := _line_label(people_name, WarnOffPlaces.people_color(faction), HudWorkVocab.WORK_ROW_FONT_SIZE)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var theirs := _regard_cell(band_labor.goodwill_row("known", faction), cuts, true)
	if theirs != null:
		head.add_child(theirs)
	var ours := _regard_cell(band_labor.goodwill_row("own", faction), cuts, false)
	if ours != null:
		if theirs != null:
			head.add_child(_cell(HudDealingsVocab.ROW_SEPARATOR, HudStyle.INK_FAINT))
		head.add_child(ours)
	row.add_child(head)

	var word_line := _word_line(band_labor, cuts, faction)
	if word_line != null:
		row.add_child(word_line)

	var warn := band_labor.warn_off()
	var hostility := warn.hostility_with(faction)
	if not hostility.is_empty():
		row.add_child(_hostile_line(hostility))
	if mode == MODE_FULL:
		var places := _places_row(faction, band_labor, actions)
		if places != null:
			row.add_child(places)

	if mode == MODE_FULL or not treaty.is_empty():
		row.add_child(_treaty_line(treaty))
	if mode != MODE_READ_ONLY:
		row.add_child(_build_strip(faction, band_labor, not treaty.is_empty(),
			hospitality_state(faction, band_labor, policy), actions, not hostility.is_empty(), mode))
	return row

## The treaty in force in words, its first turn on the hover, or `No treaty`.
static func _treaty_line(treaty: Dictionary) -> Label:
	var text := HudDealingsVocab.TREATY_NONE
	var tip := HudDealingsVocab.TREATY_NONE
	var ink := HudStyle.INK_FAINT
	if not treaty.is_empty():
		text = HudDealingsVocab.terms_text(Dictionary(treaty.get("terms", {})))
		tip = "\n".join(PackedStringArray([text,
			HudDealingsVocab.TREATY_SINCE_FORMAT % int(treaty.get("formed_turn", 0))]))
		ink = HudStyle.INK_DIM
	var line := _line_label(text, ink, HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
	HudWidgets.set_label_tooltip(line, tip)
	return line

## One regard cell (`They: friendly`), or `null` where the sim published no row or no cuts. The hover
## gives the whole sentence and the reasons; the word itself is the only thing on the row.
static func _regard_cell(goodwill: Dictionary, cuts: Dictionary, theirs: bool) -> Label:
	if goodwill.is_empty():
		return null
	var word := HudDealingsVocab.goodwill_word(float(goodwill.get("total", 0.0)), cuts)
	if word == "":
		return null
	var cell := _cell((HudDealingsVocab.THEY_FORMAT if theirs else HudDealingsVocab.WE_FORMAT) % word,
		_word_ink(word))
	cell.set_meta(HudDealingsVocab.PEOPLE_GOODWILL_META, "known" if theirs else "own")
	var headline := HudDealingsVocab.THEY_TOOLTIP_FORMAT % [word, int(goodwill.get("reported_turn", 0))] \
		if theirs else HudDealingsVocab.WE_TOOLTIP_FORMAT % word
	HudWidgets.set_label_tooltip(cell, _reasons_tooltip(headline, HudDealingsVocab.reason_lines(goodwill),
		HudDealingsVocab.GOODWILL_REASONS_NONE))
	return cell

## A hover: the sentence, then `Because of:` and the reasons, or `none_line`, the line saying nothing has moved it.
static func _reasons_tooltip(headline: String, reasons: PackedStringArray, none_line: String) -> String:
	var lines := PackedStringArray([headline])
	if reasons.is_empty():
		lines.append(none_line)
	else:
		lines.append(HudDealingsVocab.REASONS_HEAD)
		lines.append_array(reasons)
	return "\n".join(lines)

## The word line, or `null` when neither row carries a word. THEIR word is the `own` row's, OUR word is the
## `known` row's -- never the other way round. Each cell clips, so the line cannot widen the panel.
static func _word_line(band_labor: HudBandLaborState, cuts: Dictionary, faction: int) -> HBoxContainer:
	var theirs := _word_cell(band_labor.goodwill_row("own", faction), cuts, false)
	var ours := _word_cell(band_labor.goodwill_row("known", faction), cuts, true)
	if theirs == null and ours == null:
		return null
	var line := HBoxContainer.new()
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_theme_constant_override("separation", HudWorkVocab.ZONE_HEAD_SEPARATION)
	if theirs != null:
		line.add_child(theirs)
	if ours != null:
		line.add_child(ours)
	return line

## One word cell (`Their word: trusted`), or `null` where there is no row or no cuts. `ours` marks the
## `known` row (what they hold of OUR word); otherwise it is the `own` row (their word to us).
static func _word_cell(goodwill: Dictionary, cuts: Dictionary, ours: bool) -> Label:
	if goodwill.is_empty():
		return null
	var word := HudDealingsVocab.word_word(float(goodwill.get("word_total", 0.0)), cuts)
	if word == "":
		return null
	var cell := _line_label((HudDealingsVocab.OUR_WORD_FORMAT if ours else HudDealingsVocab.THEIR_WORD_FORMAT) % word,
		_trust_ink(word), HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
	cell.set_meta(HudDealingsVocab.PEOPLE_WORD_META, "known" if ours else "own")
	var headline := HudDealingsVocab.OUR_WORD_TOOLTIP_FORMAT % [word, int(goodwill.get("reported_turn", 0))] \
		if ours else HudDealingsVocab.THEIR_WORD_TOOLTIP_FORMAT % word
	HudWidgets.set_label_tooltip(cell, _reasons_tooltip(headline, HudDealingsVocab.word_reason_lines(goodwill),
		HudDealingsVocab.WORD_REASONS_NONE))
	return cell

## Doubted in amber, trusted healthy, untested dim.
static func _trust_ink(word: String) -> Color:
	match word:
		HudDealingsVocab.WORD_DOUBTED:
			return HudStyle.WARN
		HudDealingsVocab.WORD_TRUSTED:
			return HudStyle.HEALTHY
	return HudStyle.INK_DIM

## Wary in amber beside the sentence it explains, friendly healthy, neutral dim.
static func _word_ink(word: String) -> Color:
	match word:
		HudDealingsVocab.WORD_WARY:
			return HudStyle.WARN
		HudDealingsVocab.WORD_FRIENDLY:
			return HudStyle.HEALTHY
	return HudStyle.INK_DIM

## `Propose a treaty · End treaty · Welcome`. End treaty exists only where a treaty is in force;
## each link is greyed (never hidden) where its Callable is missing.
static func _build_strip(faction: int, band_labor: HudBandLaborState, has_treaty: bool, hospitality: Dictionary,
		actions: Dictionary, hostile: bool, mode: String) -> HBoxContainer:
	var strip := HBoxContainer.new()
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.add_theme_constant_override("separation", HudWorkVocab.ZONE_HEAD_SEPARATION)
	strip.set_meta(HudDealingsVocab.PEOPLE_ACTION_META, faction)
	var entries: Array[Dictionary] = [{
		"id": HudDealingsVocab.PEOPLE_ACTION_PROPOSE, "text": HudDealingsVocab.TREATY_PROPOSE_LABEL,
		"tip": HudDealingsVocab.TREATY_PROPOSE_TOOLTIP, "ink": HudStyle.SIGNAL, "args": [faction]}]
	if hostile:
		# At war a treaty cannot be proposed; the way out is peace.
		entries[0] = {"id": HudDealingsVocab.PEOPLE_ACTION_OFFER_PEACE, "text": HudWarnVocab.OFFER_PEACE_LABEL,
			"tip": HudWarnVocab.OFFER_PEACE_TIP, "ink": HudStyle.SIGNAL, "args": [faction]}
	if has_treaty:
		entries.append({"id": HudDealingsVocab.PEOPLE_ACTION_END, "text": HudDealingsVocab.TREATY_END_LABEL,
			"tip": HudDealingsVocab.TREATY_END_TOOLTIP, "ink": HudStyle.DANGER, "args": [faction]})
	if not hostile and not band_labor.can_treat_with(faction):
		# Greyed, never hidden, and the hover says the true reason: the sim's list leaves a people out for either.
		entries[0]["reason"] = HudDealingsVocab.TREATY_NO_TOUCH_REASON if not band_labor.in_touch_with(faction) \
			else HudDealingsVocab.TREATY_NO_TRIBE_REASON
	if mode == MODE_NO_TRIBE and not hostile:
		entries.remove_at(0)
	var open := bool(hospitality["open"])
	var source := String(hospitality["source"])
	entries.append({"id": HudDealingsVocab.PEOPLE_ACTION_HOSPITALITY,
		"text": HudDealingsVocab.HOSPITALITY_OPEN_LABEL if open else HudDealingsVocab.HOSPITALITY_CLOSED_LABEL,
		"tip": _hospitality_tooltip(source), "ink": HudStyle.INK_DIM, "args": [faction, not open]})
	for entry in entries:
		var callback: Callable = actions.get(entry["id"], Callable())
		var args: Array = entry["args"]
		var link := HudWidgets.build_inline_link(String(entry["text"]), entry["ink"] as Color,
			func() -> void:
				if callback.is_valid():
					callback.callv(args))
		var reason := String(entry.get("reason", ""))
		link.tooltip_text = reason if reason != "" else String(entry["tip"])
		link.set_meta(HudDealingsVocab.PEOPLE_ACTION_META, String(entry["id"]))
		link.disabled = not callback.is_valid() or reason != ""
		strip.add_child(link)
	return strip

## `Hostile since turn N · they attacked first`, in danger ink, with the war leader on the hover when named.
static func hostile_text(hostility: Dictionary) -> String:
	var who := HudWarnVocab.HOSTILE_WHO_US if int(hostility.get("started_by", -1)) == HudConst.PLAYER_FACTION_ID \
		else HudWarnVocab.HOSTILE_WHO_THEM
	return HudWarnVocab.HOSTILE_FORMAT % [int(hostility.get("since_turn", 0)), who]


static func _hostile_line(hostility: Dictionary) -> Label:
	var line := _line_label(hostile_text(hostility), HudStyle.DANGER, HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
	var tip := HudWarnVocab.HOSTILE_TIP
	var leader := String(hostility.get("war_leader", ""))
	if leader != "":
		tip = HudWarnVocab.HOSTILE_WAR_LEADER_FORMAT % leader + "\n" + tip
	HudWidgets.set_label_tooltip(line, tip)
	return line

## **THE PLACES ROW** (#844): one bordered button for a people we share sites with -- their colour's hex outline, `2 shared
## sites`, the swatch and count of each state that is open, and `→`. It opens the "Shared sites" screen on that people. `null`
## when there is no shared site.
static func _places_row(faction: int, band_labor: HudBandLaborState, actions: Dictionary) -> Button:
	var ctx := WarnOffPlaces.context(band_labor, HudConst.PLAYER_FACTION_ID)
	var places := WarnOffPlaces.shared_sites(WarnOffPlaces.places_for(faction, ctx))
	if places.is_empty():
		return null
	var us := int(ctx["us"])
	var button := Button.new()
	button.name = HudWarnVocab.PLACES_ROW_NAME_PREFIX + str(faction)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.tooltip_text = HudWarnVocab.PLACES_ROW_TIP if band_labor.has_tribe() else HudWarnVocab.PLACES_ROW_TIP_SOLDIERS
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	HudStyle.apply_button(button, "ghost")
	var line := HBoxContainer.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP)
	line.add_child(WarnHexMark.outline_of(faction))
	var total := _line_label(HudWarnVocab.PLACES_ONE if places.size() == 1 else HudWarnVocab.PLACES_FORMAT % places.size(),
		HudStyle.INK, HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
	total.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	total.clip_text = false
	total.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	line.add_child(total)
	var counts := WarnOffPlaces.counts(places)
	for state in WarnOffPlaces.ROW_STATES:
		var n := int(counts.get(state, 0))
		if n > 0:
			line.add_child(WarnHexMark.for_state(state, us, faction))
			var count := _line_label(str(n), HudStyle.INK_DIM, HudWorkVocab.ALLOC_SECTION_FONT_SIZE)
			count.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			count.clip_text = false
			count.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			line.add_child(count)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(spacer)
	line.add_child(_cell(HudWarnVocab.PLACES_ROW_ARROW, HudStyle.SIGNAL))
	button.add_child(line)
	line.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	line.offset_left = HudWarnVocab.PLACES_ROW_PADDING
	line.offset_right = -HudWarnVocab.PLACES_ROW_PADDING
	for cell in line.get_children():
		(cell as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	button.custom_minimum_size.y = HudWarnVocab.PLACES_ROW_HEIGHT
	var callback: Callable = actions.get(HudDealingsVocab.PEOPLE_ACTION_PLACES, Callable())
	button.pressed.connect(func() -> void:
		if callback.is_valid():
			callback.call(faction))
	return button

static func _hospitality_tooltip(source: String) -> String:
	match source:
		SOURCE_TREATY:
			return HudDealingsVocab.HOSPITALITY_TREATY_TOOLTIP
		SOURCE_OVERRIDE:
			return HudDealingsVocab.HOSPITALITY_OVERRIDE_TOOLTIP
	return HudDealingsVocab.HOSPITALITY_DEFAULT_TOOLTIP

static func _line_label(text: String, ink: Color, font_size: int) -> Label:
	var label := Label.new()
	label.text = text
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.clip_text = true
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", ink)
	label.add_theme_font_size_override("font_size", font_size)
	return label

static func _cell(text: String, ink: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", ink)
	label.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
	return label
