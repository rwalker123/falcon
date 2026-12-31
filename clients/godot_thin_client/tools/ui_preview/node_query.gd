## Generic node/text lookups over a rendered HUD subtree.
##
## Lifted out of `tools/ui_preview.gd` — pure, harness-free helpers, so that adding a state
## to one arc does not touch the same file as adding a state to another. See
## `.claude/rules/client/test-harnesses.md`.

## **A WARNING IS SHOWN AS ART** — a `TextureRect` wearing the bundled `warn` symbol, or a rich-text
## label carrying its `[img]`. The art replaced the `⚠` glyph at render time, so an assertion that
## "a warning is shown here" reads this instead of the glyph; it still fails when the warning goes away.
## Also true while the art is MISSING and the glyph Label stands in (the fallback is a warning too).
static func has_warn_art(root: Node) -> bool:
	return has_symbol_art(root, SymbolSprites.KEY_WARN)

## **THE SAME CLAIM FOR ANY SYMBOL KEY** (`SymbolSprites.GLYPHS`): `root` or a descendant wears that symbol's art
## as a `TextureRect`, a `Button` icon or a rich-text `[img]`. Also true while the art is MISSING and a Label
## carries the glyph (the fallback is the same mark), so it fails only when the mark is gone altogether.
static func has_symbol_art(root: Node, key: String) -> bool:
	if root == null:
		return false
	var tex := SymbolSprites.for_symbol(key)
	if tex != null and root is TextureRect and (root as TextureRect).texture == tex:
		return true
	if tex != null and root is Button and (root as Button).icon == tex:
		return true
	if root is RichTextLabel and (root as RichTextLabel).text.contains(String(SymbolSprites.SPRITE_PATHS[key])):
		return true
	if tex == null and has_label_containing(root, SymbolSprites.glyph_for(key)):
		return true
	for child in root.get_children():
		if has_symbol_art(child, key):
			return true
	return false

static func has_label_containing(root: Node, text: String) -> bool:
	if root == null:
		return false
	if root is Label and (root as Label).text.contains(text):
		return true
	if root is RichTextLabel and (root as RichTextLabel).text.contains(text):
		return true
	for child in root.get_children():
		if has_label_containing(child, text):
			return true
	return false

## **THE FIRST LABEL CONTAINING `text`, AS ITS WHOLE TEXT** — the reading half of
## `has_label_containing`, for a claim that two renders produced the SAME line rather than that each
## contains one number. Two `contains` assertions are satisfied by two different labels; comparing the
## labels is what makes "nothing moved" a claim. `""` when none matched, which fails a comparison
## rather than satisfying it.
static func label_containing(root: Node, text: String) -> String:
	if root == null:
		return ""
	if root is Label and (root as Label).text.contains(text):
		return (root as Label).text
	if root is RichTextLabel and (root as RichTextLabel).text.contains(text):
		return (root as RichTextLabel).text
	for child in root.get_children():
		var found := label_containing(child, text)
		if found != "":
			return found
	return ""

## ⛔ **A STACKED ACTION BUTTON MATCHES ON ITS FIRST LINE, and without that every claim about the
## tile card's `Assign … ▸` faces would fail rather than testify.** Since those became TWO-LINE
## controls (`HudWidgets.build_stacked_action_button` — the label over the source's standing summary),
## the face is a `Label` painted over an EMPTY-`text` `Button`, so a `text` match alone finds nothing.
## What comes back is still the PRESSABLE button, which is what every caller does with it.
static func find_button_by_text(root: Node, text: String) -> Button:
	if root == null:
		return null
	if root is Button and (root as Button).text == text:
		return root as Button
	if root is Control and (root as Control).has_meta(HudWidgets.STACKED_ACTION_CELL_META) \
			and action_button_face(root as Control) == text:
		return stacked_action_button(root as Control)
	for child in root.get_children():
		var found := find_button_by_text(child, text)
		if found != null:
			return found
	return null

## What a tile-card action button READS, whichever shape it is — a plain `Button.text` (`Move`,
## the herd's `Assign … ▸`) or a stacked cell's first line. Callers assert against this rather than `Button.text`,
## which is empty by construction on a stacked one.
static func action_button_face(node: Node) -> String:
	var cell := stacked_action_cell(node)
	if cell != null:
		var label := find_meta_node(cell, HudWidgets.STACKED_ACTION_LABEL_META)
		return (label as Label).text if label is Label else ""
	return (node as Button).text if node is Button else ""

## The stacked CELL a node belongs to — the node itself, or the ancestor that carries the meta when a
## caller is holding the pressable `Button` out of `find_button_by_text`.
static func stacked_action_cell(node: Node) -> Control:
	var walk := node
	while walk != null:
		if walk is Control and (walk as Control).has_meta(HudWidgets.STACKED_ACTION_CELL_META):
			return walk as Control
		walk = walk.get_parent()
	return null

## A stacked cell's own `Button` — the child carrying the click, the stylebox and the tooltip.
static func stacked_action_button(cell: Control) -> Button:
	if cell == null:
		return null
	for child in cell.get_children():
		if child is Button:
			return child as Button
	return null

## A stacked cell's SECOND LINE — the standing summary flow, or `null` on a source nobody works.
## `node` may be the cell or the button, so a caller holding either can ask.
static func stacked_action_summary(node: Node) -> Control:
	var cell := stacked_action_cell(node)
	if cell == null:
		return null
	return find_meta_node(cell, HudWidgets.STACKED_ACTION_BODY_META) as Control

## A compose sheet's COMMIT button by its own meta, never by face: the face is the thing every crew-noun
## assertion is ABOUT (`Forage` / `Tend` / `Hunt Here` / `Unassign`), so finding it by text could only
## ever confirm the string the caller already assumed.
static func compose_commit_button(root: Node) -> Button:
	var node := find_meta_node(root, HudWidgets.COMPOSE_COMMIT_META)
	return node as Button if node is Button else null

static func find_policy_rung(root: Node, policy: String) -> Button:
	if root == null:
		return null
	if root is Button and (root as Button).get_meta(HudWidgets.POLICY_RUNG_META, "") == policy:
		return root as Button
	for child in root.get_children():
		var found := find_policy_rung(child, policy)
		if found != null:
			return found
	return null

## The first node under `root` carrying `meta` — the identity finder for the three 4b controls, which
## carry no text at all (the chart) or a face made of live numbers (the targets, the verdict). A text
## match on any of them would find nothing and pass, which is the failure this idiom exists to avoid.
static func find_meta_node(root: Node, meta: String) -> Node:
	if root == null:
		return null
	if root is Control and (root as Control).has_meta(meta):
		return root
	for child in root.get_children():
		var found := find_meta_node(child, meta)
		if found != null:
			return found
	return null

## `find_meta_node`, SKIPPING any subtree queued for deletion. A control edit rebuilds the compose block and
## `queue_free`s the previous generation's root, whose descendants stay in the tree - un-flagged - until the
## frame ends, so a plain first-match finder can read the generation that was just replaced.
static func find_live_meta_node(root: Node, meta: String) -> Node:
	if root == null or root.is_queued_for_deletion():
		return null
	if root is Control and (root as Control).has_meta(meta):
		return root
	for child in root.get_children():
		var found := find_live_meta_node(child, meta)
		if found != null:
			return found
	return null

## The Max stepper's `-` / `+` buttons under `root` (#871), found by their aria names - the controls a
## compose sheet's crew is now bounded through.
static func find_max_button(root: Node, aria: String) -> Button:
	if root == null:
		return null
	if root is Button and (root as Button).tooltip_text == aria \
			and not (root as Button).is_queued_for_deletion():
		return root as Button
	for child in root.get_children():
		var found := find_max_button(child, aria)
		if found != null:
			return found
	return null

## The deepest descendant setting a row's minimum width, named by its face — so a failure says WHICH
## control is too wide rather than only that the row is.
static func widest_control_face(root: Control) -> String:
	var best: Control = root
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
			if child is Control and (child as Control).get_combined_minimum_size().x \
					> best.get_combined_minimum_size().x:
				best = child as Control
	var face := ""
	if best is Button:
		face = (best as Button).text
	elif best is Label:
		face = (best as Label).text
	elif best is RichTextLabel:
		face = (best as RichTextLabel).get_parsed_text()
	return "%s(%.0f) %s" % [best.get_class(), best.get_combined_minimum_size().x, face.substr(0, 40)]


## **THE RENDERED reason rows of an OPEN turn-orb popover**, in the order they are drawn, each as
## `{label, detail, jump}` read off the Labels themselves — never off `TurnOrb._entries`. A registry
## read would pass on a row the popover never drew, and it would also skip the sort `set_attention`
## applies, so a claim about which row sits ABOVE which could not be made against it. The popover body
## is a header, one Button per entry, and a footer whose Advance button is nested one level deeper —
## so the body's DIRECT Button children are exactly the reason rows.
##
## Takes the ORB NODE rather than the harness: it is `turn_orb`'s original helper, moved here when the
## `starting_loadout` chapter became a second caller, which is the rule for a helper two chapters need.
static func turn_orb_popover_rows(orb: Node) -> Array:
	var rows: Array = []
	if orb == null:
		return rows
	var pop = orb._popover
	if pop == null or pop.get_child_count() == 0:
		return rows
	for row_node in pop.get_child(0).get_children():
		if not (row_node is Button) or row_node.get_child_count() == 0:
			continue
		# The row is stripe / icon / text stack / jump, and the text stack is the only VBox in it, so
		# the label/detail pair is reached structurally rather than by counting siblings.
		for cell in row_node.get_child(0).get_children():
			if not (cell is VBoxContainer) or cell.get_child_count() < 2:
				continue
			# **AND THE AFFORDANCE**, which is the last child of the row's own HBox: `Jump ->` for a
			# locating row, `Open >` for a non-locating kind that a panel branch answers, and EMPTY for
			# one that neither locates nor opens. Read here rather than asserted off the kind, because
			# the failure this catches is a row that WEARS the affordance and does nothing when pressed.
			var jump := ""
			var last: Node = row_node.get_child(0).get_child(row_node.get_child(0).get_child_count() - 1)
			if last is Label:
				jump = String((last as Label).text)
			rows.append({
				"label": String((cell.get_child(0) as Label).text),
				"detail": String((cell.get_child(1) as Label).text),
				"jump": jump,
				# **AND THE ROW ITSELF**, so a caller can PRESS the row it just read rather than fake
				# the orb's signal — the affordance and what the press actually reaches are two
				# different claims, and a producer with more than one subject can get the second one
				# wrong while every rendered word is right.
				"button": row_node,
			})
			break
	return rows

# ---- the vitals issue cards (#1008) -------------------------------------------------------------

## The RichTextLabel under `root` whose BBCode carries a `[url=<meta>]` run, or null.
static func find_url_label(root: Node, meta: String) -> RichTextLabel:
	if root is RichTextLabel and (root as RichTextLabel).text.contains("[url=%s]" % meta):
		return root as RichTextLabel
	for child in root.get_children():
		var found := find_url_label(child, meta)
		if found != null:
			return found
	return null

## Click a vitals row's disclosure the way the engine does (`meta_clicked` with the run's own meta). A
## second call on the same key dismisses it. False when no label offers the meta.
static func click_disclosure(hud: Node, key: String) -> bool:
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + key
	var label := find_url_label(hud, meta)
	if label == null:
		return false
	label.meta_clicked.emit(meta)
	return true

## The open popover's issue cards (each carries `vitals_issue_tone`), in order.
static func popover_cards(hud: Node) -> Array:
	var box = hud._disclosures._breakdown_cards_box
	if box == null:
		return []
	return box.get_children().filter(func(c): return c.has_meta("vitals_issue_tone"))

## Every Label / Button text under `node`, one per line.
static func texts_under(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	elif node is Button:
		out += (node as Button).text + "\n"
	for child in node.get_children():
		out += texts_under(child)
	return out

static func cards_text(hud: Node) -> String:
	var out := ""
	for card in popover_cards(hud):
		out += texts_under(card)
	return out

## The bottom panel's verb link for one of `acts` (`HudLandPanelVocab.ACT_*`), showing now; `null` without one.
static func panel_verb(root: Node, acts: Array) -> Button:
	var row := root.find_child("Verbs", true, false) as Control
	if row == null or not row.is_visible_in_tree():
		return null
	for child in row.get_children():
		var button := child as Button
		if button != null and button.visible and not button.is_queued_for_deletion() \
				and acts.has((button.get_meta(LandPanel.ACTION_META, {}) as Dictionary).get(HudLandPanelVocab.ACTION, "")):
			return button
	return null
