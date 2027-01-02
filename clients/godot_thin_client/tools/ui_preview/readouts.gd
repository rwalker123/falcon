## Reading structured values back out of rendered HUD text.
##
## Lifted out of `tools/ui_preview.gd` — pure, harness-free helpers, so that adding a state
## to one arc does not touch the same file as adding a state to another. See
## `.claude/rules/client/test-harnesses.md`.

const Spine := preload("res://tools/ui_preview/compose_vocab.gd")
const Q := preload("res://tools/ui_preview/node_query.gd")
const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## Nothing in the new look is smaller.
const SMALLEST_TEXT := 18

## What `crew_target_count` answers when the open sheet drew no chart model at all. It is deliberately not
## `-1`: `SourceForecast.NO_CREW_ANSWER` is `-1` and rides the model of a chart that IS drawn - the source
## no crew reaches - so the two stay two readings.
const CREW_TARGET_ABSENT := DrawerComposeController.CHART_TARGET_ABSENT

## The chart model's two crew targets, by key. They are no longer pills (the sim staffs the crew from the
## floor, #871) but the arithmetic is the sheet's verdict and forecast, and these name it.
const TARGET_CLEAR := "crew_to_clear"
const TARGET_HOLD := "crew_to_hold"

## One of the open sheet's chart-model crew targets - `drawer` is `h._hud._drawercompose`.
static func crew_target_count(drawer: DrawerComposeController, key: String) -> int:
	return drawer.chart_crew_target(key)

## The needle for the aside's teaching line — a lesson still being earned leads with the verb.
const TEACHING_LESSON_NEEDLE := "Teaching"

## **A NEEDLE FOR A RETIRED STRING, KEPT SO IT STAYS RETIRED.** The line once forked on whether a
## build was in flight, on the premise that one multiplier paced the lesson and the build meter
## alike; the build reads no floor (`docs/plan_standing_upkeep.md` §2.2), so `TEACHING_RATE_BUILD_TAIL`
## and `TEACHING_BUILD_ONLY_FORMAT` went with the term and no HUD surface composes this any more.
## Every use of it is a NEGATIVE — see `chapters/improvements.gd` and `chapters/herd_improve.gd`.
const TEACHING_BUILD_NEEDLE := "Building at ×"

## ONE ACCOUNT'S NUMBER out of the yields row — the reading beside the unit `account` names, or
## `YIELDS_ACCOUNT_ABSENT` when that account renders no row at all. The two answers are different
## claims, and both matter here: a locked account still HAS a row (unit kept, number replaced by the
## em-dash), so an assertion that could not tell "muted" from "gone" would pass on a row the panel had
## silently dropped — which is the hidden gate this repo forbids.
##
## Structural, like the spine walk: a reading is a number Label followed by its unit Label inside one
## `HBoxContainer`, and the unit renders UPPERCASE. A `contains` over `yields_text` cannot do this
## job — `—` and `0.00` both appear in other registers of the same box.
const YIELDS_ACCOUNT_ABSENT := "<absent>"

static func yields_account_number(root: Node, account: String) -> String:
	var row := Q.find_meta_node(root, HudWidgets.YIELDS_ROW_META)
	if row == null:
		return YIELDS_ACCOUNT_ABSENT
	for pair in row.get_children():
		var lines := face_lines(pair)
		if lines.size() >= 2 and lines[1] == account.to_upper():
			return lines[0]
	return YIELDS_ACCOUNT_ABSENT

## Every magnitude-looking token in `text`, as strings — the tokens a reader would compare between
## two registers of the readout. Deliberately textual: what matters is whether the same NUMBER
## appears twice on screen, which is a claim about what is printed rather than about two floats.
static func magnitudes_in(text: String) -> Array[String]:
	var found: Array[String] = []
	for token in text.split(" ", false):
		if token.is_valid_float() and token.contains("."):
			found.append(token)
	return found

## The aside's LOCKED-ACCOUNT line alone, by its own meta — the twin of `teaching_line`, and separate
## for the same reason: its siblings move with the floor while this one does not, so a whole-aside
## comparison is satisfied by them and testifies about this sentence in neither direction.
static func locked_account_line(root: Node) -> String:
	var node := Q.find_meta_node(root, HudWidgets.READOUT_LOCKED_ACCOUNT_META)
	if node is Button:
		return (node as Button).text
	return (node as Label).text if node is Label else ""

## The CREW ROW's label — `HUNTERS` / `HERDERS` / `FORAGERS`, the crew noun the sheet resolved off the
## composed improvement axis. By meta rather than by text, because the sheet's EYEBROW two rows above
## carries the same noun in the same case (`ASSIGN HUNTERS`), so a search would match it and pass
## without ever reaching the crew row. "" when there is no crew row.
## The READOUT's ASIDE as one string — its lines joined. Found by `HudWidgets.READOUT_ASIDE_META`,
## its identity: every line is a plain Label at one size, so there is no distinguishing face, and the
## teaching line's own text carries a live multiplier that a needle would have to be re-tuned against
## every time a fixture's floor moved. "" when no aside rendered.
static func readout_aside_text(root: Node) -> String:
	var block := Q.find_meta_node(root, HudWidgets.READOUT_ASIDE_META)
	return " ".join(face_lines(block)) if block != null else ""

static func crew_row_label(root: Node) -> String:
	# The face reads `Crew`; the meta's value is the crew NOUN the sheet resolved, which is what these
	# readers are about.
	var node := Q.find_meta_node(root, HudWidgets.CREW_ROW_LABEL_META)
	return String(node.get_meta(HudWidgets.CREW_ROW_LABEL_META)).to_upper() if node is Label else ""

## **THE KEEPING-ROW READERS ARE RETIRED** (`docs/plan_standing_upkeep.md` §2.5).
## `has_crew_row_maintain` / `crew_row_maintain_note` / `maintain_verdict_text` read a stepper and a
## verdict on a compose-sheet row that no longer exists: maintenance left the tile, so the keeping is
## a band-wide standing role and a sheet composes no keeping crew. What a source's keeping costs is
## stated by `DetailFormat.at_risk_lines`, which lands in the land card and the herd drawer — and
## only where it is going UNPAID, the standing bill having been retired with the `Keeping:` row
## (issue #545): a rung whose keeping is met says nothing, so a bare row IS the good news.

## The verdict's SENTENCE — the row's Labels joined (the severity dot is a Label of the row too, so it
## leads). Found by the same meta as the severity below, because the row's two halves are one claim and
## a needle search across the sheet would match whichever line happened to carry the same number. "" when
## no verdict rendered, which fails a `contains` assertion rather than satisfying it.
static func verdict_text(root: Node) -> String:
	var node := Q.find_meta_node(root, HudWidgets.VERDICT_META)
	return " ".join(face_lines(node)) if node != null else ""

## The verdict's SEVERITY (`SourceForecast.VERDICT_*`), which is its assertable half — the sentence
## carries turn counts and percentages that move with the fixture. "" when no verdict rendered.
static func verdict_severity(root: Node) -> String:
	var node := Q.find_meta_node(root, HudWidgets.VERDICT_META)
	return String((node as Control).get_meta(HudWidgets.VERDICT_META, "")) if node != null else ""

## Every Label text under `root`, in tree order — the rung face's lines as they are stacked.
static func face_lines(root: Node) -> Array[String]:
	var lines: Array[String] = []
	if root == null:
		return lines
	if root is Label:
		lines.append((root as Label).text)
	for child in root.get_children():
		lines.append_array(face_lines(child))
	return lines

# ---- the compose sheets' SHARED VERTICAL GRAMMAR ------------------------------------------------
# The forage sheet and the hunt sheet ask the same two questions in the same act — WHICH STANCE, and
# WITH HOW MANY PEOPLE — and they must ask them in the same order, because a player moving between the
# two is reading one control layout, not two. The hunt sheet used to put its crew stepper directly
# under the band picker, i.e. staff first and decide after; both now read
#   band picker → stance picker → (hint) → crew stepper → … → improvement.
#
# A FRAME CANNOT HOLD THAT CLAIM. Two PNGs side by side show the order to a human who thinks to look,
# and nothing fails when one of them moves — which is exactly how they drifted apart. So the invariant
# is asserted as a SPINE: the ordered structural controls of the open sheet, with the prose between
# them (hints, cap notes, forecasts, gate reasons, the plant web's crop rows) deliberately EXCLUDED.
# The two webs legitimately say different things in different places; what must match is the order in
# which the controls come.

## The crew a compose sheet is SHOWING - the read-only crew number `_mount_staffed_crew` draws above the
## keepers / gear / bare bar (#871), found by its meta. It stood for the stepper's value while the crew was
## the player's; the crew is the sim's now (a snapshot row's `workers` on a working source, the forecast on
## a new one) and the player's say is the Max stepper, read by `max_stepper_value`.
##
## It exists because "the frame renders the N-worker crew" was being asserted against the model the
## harness itself had just dialed, which would pass for any number drawn. `STEPPER_VALUE_ABSENT` on a sheet
## that draws no crew, so a sheet that never opened fails an equality claim rather than satisfying it.
const STEPPER_VALUE_ABSENT := -1

## **THE MAX STEPPER'S VALUE AS DRAWN** (#871) - the number on the sheet's `Max` stepper, `0` for `No max`,
## `STEPPER_VALUE_ABSENT` where the sheet draws none. Read off the value Label's meta, and asserted against
## its text by `max_stepper_text`.
static func max_stepper_value(root: Node) -> int:
	var value := Q.find_live_meta_node(root, HudWorkVocab.MAX_STEPPER_VALUE_META)
	return STEPPER_VALUE_ABSENT if value == null \
		else int(value.get_meta(HudWorkVocab.MAX_STEPPER_VALUE_META))

## The Max stepper's FACE - `No max` or the number - `""` where the sheet draws none.
static func max_stepper_text(root: Node) -> String:
	var value := Q.find_live_meta_node(root, HudWorkVocab.MAX_STEPPER_VALUE_META)
	return "" if not (value is Label) else (value as Label).text

## The hunt sheet's gear-short sentence, `""` where it draws none.
static func gear_short_line(root: Node) -> String:
	var line := Q.find_live_meta_node(root, HudComposeVocab.GEAR_SHORT_LINE_META)
	return "" if line == null else String(line.get_meta(HudComposeVocab.GEAR_SHORT_LINE_META))


## The one stepper a job's crew has is its Max (#871); the crew itself is the sim's.
const COMPOSE_STEPPERS_PER_SHEET := 1

## How many characters of a detail card's BBCode `detail_excerpt` returns around the key it found —
## enough to carry the row's whole value cell into the run log, short enough not to swallow the rows
## either side of it (which is what would let an assertion match a neighbour's number).
const DETAIL_EXCERPT_CHARS := 96

## What `detail_excerpt` answers when the key is not on the card at all. A SENTINEL, not "", because
## an absent row and a row with an empty value are different findings and a `contains` assertion must
## fail loudly on the first rather than quietly on the second.
const DETAIL_EXCERPT_ABSENT := "<row absent>"

## A readable slice of a rendered detail card's BBCode around one row key — for the run log, so a
## failing assertion shows what the card actually SAID rather than only that it disagreed.
##
## It is also the only honest way to ASSERT on such a row: `detail_bbcode` splits a `Key: value` line
## into two colour spans, so the rendered source never contains the line contiguously, and the bare
## value is no better a needle (a `50` appears in any percentage two rows up). Excerpt from the KEY,
## then assert on what follows it.
## **THE WARN ART READ BACK AS THE GLYPH IT STANDS FOR.** The hazard glyph is swapped for tinted `[img]` art
## at render time (`SymbolSprites`), so a harness reading rendered markup would no longer find it. This puts
## the glyph back in place of each warn `[img]` — and only those — so an assertion that "the row is marked"
## still fails if the warning goes away, and one that the mark is WARN-inked still reads the colour run.
static func art_to_glyph(bbcode: String) -> String:
	var out := bbcode
	for key in SymbolSprites.SPRITE_PATHS:
		var img := RegEx.create_from_string("\\[img=\\d+x\\d+ color=#[0-9a-fA-F]{8}\\]%s\\[/img\\]"
			% String(SymbolSprites.SPRITE_PATHS[key]).replace(".", "\\."))
		out = img.sub(out, SymbolSprites.glyph_for(String(key)), true)
	return out

## A RichTextLabel's text as a reader sees it, WITH the warn art read back as its glyph: the label's own
## BBCode, art turned to the glyph, every other image and tag stripped. `get_parsed_text()` cannot say this —
## it answers one placeholder for every image, so it cannot tell a warning from a workers figure.
static func plain_glyph_text(label: RichTextLabel) -> String:
	var text := art_to_glyph(label.text)
	text = RegEx.create_from_string("\\[img[^\\]]*\\][^\\[]*\\[/img\\]").sub(text, "", true)
	return RegEx.create_from_string("\\[[^\\]]*\\]").sub(text, "", true)

static func detail_excerpt(bbcode: String, key: String) -> String:
	bbcode = art_to_glyph(bbcode)
	# A row's per-row hover region (`[url=hover:<key>]…[/url]`) is invisible markup that would otherwise
	# sit between the key and its value and spend the fixed window.
	var hover_open := RegEx.create_from_string(
		"\\[url=%s[^\\]]*\\]" % HudDisclosureVocab.ROW_HOVER_META_PREFIX)
	bbcode = hover_open.sub(bbcode, "", true).replace("[/url]", "")
	# An inline `[img]` (a rung badge's art, the door's workers figure) is a long path that would spend the
	# window without being a reading, so it is cut the way a hover run is.
	bbcode = RegEx.create_from_string("\\[img[^\\]]*\\][^\\[]*\\[/img\\]").sub(bbcode, "", true)
	var at := bbcode.find(key)
	if at < 0:
		return DETAIL_EXCERPT_ABSENT
	return bbcode.substr(at, DETAIL_EXCERPT_CHARS)

## **THE KIT ROW'S HINT LINE** — `attack 20.0 · carry 40.0 per hunter · 4 of 6 equipped · spears 74 ·
## sled 58`. A plain `Label` carrying `KitRoster.KIT_HINT_META`, so a harness makes its claim about
## the LINE rather than about a string that happens to appear on the sheet. `""` when no kit row
## rendered at all, which every assertion here distinguishes from a line that rendered differently.
static func kit_hint_line(root: Node) -> String:
	var node := Q.find_meta_node(root, KitRoster.KIT_HINT_META)
	if node is Button:
		return (node as Button).text
	return (node as Label).text if node is Label else ""

## The index of the `Key: value` row with this key, or -1. Matches the key EXACTLY (up to the
## `DetailFormat` separator) so `Foraging` cannot be found by a row that merely mentions it.
static func detail_row_index(lines: Array[String], key: String) -> int:
	var prefix := key + DetailFormat.DETAIL_KV_SEPARATOR
	for index in lines.size():
		if lines[index].begins_with(prefix):
			return index
	return -1

## A row this producer did not emit at all. Its own token rather than `""`, because an ABSENT row and
## a row that says nothing are different verdicts and an assertion has to be able to tell them apart.
const DETAIL_ROW_ABSENT := "<row absent>"

## …and what that row SAYS. **The assertion this file exists for**: a test that only proves a row is
## PRESENT proves nothing about the readout, and every road claim in the walk is about the words.
static func detail_row_value(lines: Array[String], key: String) -> String:
	var index := detail_row_index(lines, key)
	if index < 0:
		return DETAIL_ROW_ABSENT
	return lines[index].substr(key.length() + DetailFormat.DETAIL_KV_SEPARATOR.length())

## **THE WORK PARTY SECTION'S LINES, AS DRAWN** — every label under the sheet carrying
## `HudWidgets.WORK_PARTY_LINE_META`, in draw order, each read off its own meta rather than its face,
## so a claim compares what was rendered against the shipped formats and never against a string it
## assembled from the same subtree. `[]` when the sheet mounted no section, which is a READING: the
## absence claims on a sheet inside the apron are made against it.
static func work_party_lines(root: Node) -> Array:
	var lines: Array = []
	_collect_work_party_lines(root, lines)
	return lines

static func _collect_work_party_lines(node: Node, lines: Array) -> void:
	if node == null:
		return
	if node is Control and (node as Control).has_meta(HudWidgets.WORK_PARTY_LINE_META):
		lines.append(String((node as Control).get_meta(HudWidgets.WORK_PARTY_LINE_META)))
	for child in node.get_children():
		_collect_work_party_lines(child, lines)

## **THE CREW-SPLIT MARKS ON A COMPOSE SHEET**, or `null` where it draws none. A node queued for
## deletion is the previous render's and is skipped.
static func crew_split_marks(sheet: Node) -> CrewSplitMarks:
	if sheet == null:
		return null
	for node in sheet.find_children("*", "Control", true, false):
		if node is CrewSplitMarks and not _is_being_freed(node):
			return node as CrewSplitMarks
	return null

## Is this node, or any ancestor, queued for deletion? A control edit rebuilds the compose block and
## `queue_free`s the PREVIOUS generation's root, which leaves its descendants individually un-flagged
## and still in the tree until the frame ends - so a finder that asks only about the node itself reads
## the generation that was just replaced.
static func _is_being_freed(node: Node) -> bool:
	var cursor: Node = node
	while cursor != null:
		if cursor.is_queued_for_deletion():
			return true
		cursor = cursor.get_parent()
	return false

## The compose sheet's rot bullet under the PER TURN numbers (`HudWidgets.WORK_PARTY_ROT_META`), as
## `[text, severity]`, or `["", ""]` when none is drawn.
static func work_party_rot(root: Node) -> Array:
	if root == null:
		return ["", ""]
	if root is Control and (root as Control).has_meta(HudWidgets.WORK_PARTY_ROT_META):
		return [String(root.get_meta(HudWidgets.WORK_PARTY_ROT_META)),
			String(root.get_meta(HudWidgets.VERDICT_META, ""))]
	for child in root.get_children():
		var found := work_party_rot(child)
		if found[0] != "":
			return found
	return ["", ""]

# ---- the big view of what is picked ----------------------------------------------------------
# `h` is the harness node. The view is opened by the panel heading's own press and left open.

static func open_about(h) -> void:
	if not h._hud._jobs.is_about():
		var panel := h._hud._landpanel as LandPanelController
		panel._on_action(panel.facts().get("heading_action", {}), null)
	await h._settle()
	await h._settle()

static func close_about(h) -> void:
	h._hud.close_job_big()
	await h._settle()

## The open view's section of that id, `{}` where it has none.
static func about_section(h, id: String) -> Dictionary:
	for section: Dictionary in h._hud._jobs.model().get("sections", []):
		if String(section.get(Job.ID, "")) == id:
			return section
	return {}

## The named row of a section (`What is picked`'s facts by default): `{name, value, tone, tooltip, action}`,
## `{}` where there is none.
static func about_row(h, name: String, section: String = Job.SECTION_ABOUT) -> Dictionary:
	for row: Dictionary in about_section(h, section).get("rows", []):
		if String(row["name"]) == name:
			return row
	return {}

static func about_value(h, name: String, section: String = Job.SECTION_ABOUT) -> String:
	return String(about_row(h, name, section).get("value", ""))

## Every word the view draws, a line to each, and the smallest type among them.
static func about_drawn(h) -> Dictionary:
	var words: Array[String] = []
	var smallest := SMALLEST_TEXT * 10
	for node in (h._hud._jobs.view as BigView).find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree() or not (control is Label or control is Button):
			continue
		var text := String(control.get("text"))
		if text == "":
			continue
		words.append(text)
		smallest = mini(smallest, control.get_theme_font_size("font_size"))
	return {"text": "\n".join(PackedStringArray(words)), "smallest": smallest}

## Every column of the panel is written out, with every line of its hover that says something new.
static func assert_columns_written_out(h, label: String) -> void:
	var columns: Array = (h._hud._landpanel as LandPanelController).facts().get("columns", [])
	# Written, or on the hover of the row it is about.
	var said := String(about_drawn(h)["text"]).to_lower()
	for node: Node in (h._hud._jobs.view as BigView).find_children("*", "Control", true, false):
		said += "\n" + (node as Control).tooltip_text.to_lower()
	var missing: Array[String] = []
	for column: Dictionary in columns:
		if about_section(h, Job.ABOUT_COLUMN_ID % column["id"]).is_empty():
			missing.append(String(column["id"]))
			continue
		for line: String in String(column.get("tooltip", "")).split("\n", false):
			# Clause by clause: one two lines share is written once.
			for clause: String in JobModelAbout.clean(line).split(Job.ABOUT_JOIN_DOT, false):
				var words := clause.strip_edges()
				if words != "" and not said.contains(words.to_lower()):
					missing.append("%s: %s" % [column["id"], words])
	h._assert_hud("%s: all %d columns are written out with their hovers (missing %s)"
		% [label, columns.size(), str(missing)], missing.is_empty())

static func assert_well_formed(h, label: String) -> void:
	var drawn := about_drawn(h)
	var text := String(drawn["text"])
	var bad: Array[String] = []
	for mark: String in ["/turn", "⚠", "▰", "▱", "[color", "[hint", "[url", "≈", " tiles", "🐄", "⚑"]:
		if text.contains(mark):
			bad.append(mark)
	h._assert_hud("%s: no `/turn`, glyph, meter or markup (%s)" % [label, str(bad)], bad.is_empty())
	h._assert_hud("%s: nothing under 18 px (%d)" % [label, drawn["smallest"]],
		int(drawn["smallest"]) >= SMALLEST_TEXT)

# ---- the words of what is picked, off their producers ----------------------------------------
# For claims about a line producer's own wording and order; the big view is written from these lines.

## The picked thing's lines; `ctx` takes their row hovers.
static func picked_lines(h, ctx: DetailFormat.Context = null) -> Array[String]:
	return h._hud._drawer.about_lines(ctx if ctx != null else DetailFormat.Context.new())["lines"]

static func picked_text(h) -> String:
	return "\n".join(PackedStringArray(picked_lines(h)))

# ---- the panel's columns and doors ------------------------------------------------------------

## The panel's column of that id, `{}` where it has none.
static func panel_column(h, id: String) -> Dictionary:
	for column: Dictionary in (h._hud._landpanel as LandPanelController).facts().get("columns", []):
		if String(column.get("id", "")) == id:
			return column
	return {}

static func press_panel(h, action: Dictionary) -> void:
	(h._hud._landpanel as LandPanelController)._on_action(action, null)

## The panel's band verb for `mission`, `{word, enabled, reason, action}`, `{}` where it offers none.
static func panel_verb(h, mission: String) -> Dictionary:
	for verb: Dictionary in (h._hud._landpanel as LandPanelController).facts().get("verbs", []):
		var action: Dictionary = verb.get("action", {})
		if action.get(HudLandPanelVocab.ACTION, "") == HudLandPanelVocab.ACT_VERB \
				and action.get("mission", "") == mission:
			return verb
	return {}

## The registry ids of the band verbs the panel offers, in order.
static func verb_ids(h) -> Array[StringName]:
	var ids: Array[StringName] = []
	for verb: Dictionary in (h._hud._landpanel as LandPanelController).facts().get("verbs", []):
		var action: Dictionary = verb.get("action", {})
		if action.get(HudLandPanelVocab.ACTION, "") == HudLandPanelVocab.ACT_VERB:
			ids.append(StringName(HudComposeVocab.verb_for_mission(
				String(action["mission"]))[HudComposeVocab.VERB_KEY_ID]))
	return ids

## Where the open verb's sheet stands: the big view for Scout, Trade and Split, else the left card.
static func verb_surface(h) -> Node:
	var forms: BandFormController = h._hud._jobs.forms
	return forms.view if forms.is_open() else h._hud.allocation_panel


## The open verb's sheet, or `null`.
static func verb_form(h) -> Control:
	var surface := verb_surface(h)
	if surface is BandFormView:
		return surface as Control
	return Q.find_meta_node(surface, HudWidgets.VERB_FORM_META) as Control


## The mission the open verb's sheet is for, "" with none.
static func verb_form_mission(h) -> String:
	var form := verb_form(h)
	if form == null:
		return ""
	if form is BandFormView:
		return (form as BandFormView).mission()
	return String(form.get_meta(HudWidgets.VERB_FORM_META, ""))


## One block of the open form's model, `{}` with none: by `kind`, and for a pick by its `id`.
static func form_block(h, kind: String, id: String = "") -> Dictionary:
	var forms: BandFormController = h._hud._jobs.forms
	for block: Dictionary in forms.view.model().get("blocks", []):
		if String(block["kind"]) == kind and (id == "" or String(block.get("id", "")) == id):
			return block
	return {}


## One choice of a form's spinner (`strangers`, `mode`), `{}` with none.
static func form_option(h, id: String, option: String) -> Dictionary:
	for entry: Dictionary in form_block(h, "pick", id).get("options", []):
		if String(entry["id"]) == option:
			return entry
	return {}


static func form_chosen(h, id: String) -> String:
	return String(form_block(h, "pick", id).get("chosen", ""))


## Step the spinner's own arrow until `option` is chosen; `false` where the arrows do not reach it.
static func choose(h, id: String, option: String) -> bool:
	var forms: BandFormController = h._hud._jobs.forms
	for _press in form_block(h, "pick", id).get("options", []).size():
		if form_chosen(h, id) == option:
			return true
		var arrow := forms.view.find_child(id + "_next", true, false) as Button
		if arrow == null or arrow.disabled:
			break
		arrow.pressed.emit()
		await h._settle()
	return form_chosen(h, id) == option


## Press the panel's verb as a click on it does; `false` where the panel offers none.
static func press_verb(h, mission: String) -> bool:
	var verb := panel_verb(h, mission)
	if verb.is_empty():
		return false
	press_panel(h, verb["action"])
	return true

## Every word a panel column carries on its face.
static func panel_column_words(h, id: String) -> String:
	var column := panel_column(h, id)
	return " ".join(PackedStringArray([String(column.get("figure", "")), String(column.get("side", "")),
		String(column.get("tail", "")), String(column.get("note", ""))]))

## The word on that door: the heading's verb, or the workers' column's name.
static func herd_door_word(h) -> String:
	# An open herd job is its own door: its crew's noun is the word.
	var jobs: JobController = h._hud._jobs
	if jobs.is_picked_herd():
		for column: Dictionary in jobs.model().get("columns", []):
			if String(column.get("id", "")) == "hands":
				return HudComposeVocab.HERD_CREW_LABEL if String(column.get("name", "")) == Job.HERDERS \
					else HudComposeVocab.HUNT_CREW_LABEL
	for verb: Dictionary in (h._hud._landpanel as LandPanelController).facts().get("verbs", []):
		if (verb.get("action", {}) as Dictionary).get(HudLandPanelVocab.ACTION, "") == HudLandPanelVocab.ACT_HERD:
			return String(verb.get("word", ""))
	return String(panel_column(h, "workers").get("name", ""))

## What the panel says of the picked herd's crew on its column's hover. The panel stands only on a hex, so
## the herd is picked on its own.
static func herd_crew_hover(h, herd: Dictionary) -> String:
	var on_hex := herd.duplicate(true)
	on_hex["tile_info"] = {"x": int(herd.get("x", 0)), "y": int(herd.get("y", 0)), "visibility_state": "active"}
	h._show_herd(on_hex)
	await h._settle()
	# A herd that opens as its job says this on the hover of its people.
	var jobs: JobController = h._hud._jobs
	if jobs.is_picked_herd():
		var crew: JobRow.Part = h._hud._landpanel.view.job_row().part(JobParts.CREW)
		return "" if crew == null else (crew as JobRow.Crew).button.tooltip_text
	return String(panel_column(h, "workers").get("tooltip", ""))
