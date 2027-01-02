extends RefCounted

## The tile card's DOOR ROWS, read the way a player meets them: through the RENDERED markup of
## `%TileDetail` and its real `meta_clicked` / `meta_hover_*` signals. Every helper takes the HUD node and
## reads the markup the label actually holds, so a claim made through here is about what is drawn, never
## about the producer's own registry.
##
## A row is found by its KEY (`Foraging`, `Wood`, `Road`, `Ancestors`, ...) and an occurrence, because keys
## repeat (a hex with two roads carries two `Road` rows).

const URL_OPEN := "[url="

## Every door meta wrapping the key cell of a row named `key`, in row order.
static func metas_for(hud: Node, key: String) -> Array[String]:
	var out: Array[String] = []
	var markup := _markup(hud)
	# A door's name is the link: full ink, underlined.
	var needle := "][u][color=#%s]%s[/color][/u][/url]" % [_hex(HudStyle.INK_HEX), key]
	var at := markup.find(needle)
	while at >= 0:
		var open := markup.rfind(URL_OPEN, at)
		var meta := markup.substr(open + URL_OPEN.length(), at - open - URL_OPEN.length())
		if meta.begins_with(HudDisclosureVocab.DOOR_META_PREFIX):
			out.append(meta)
		at = markup.find(needle, at + needle.length())
	return out

## The door meta of the `nth` row named `key`, `""` where that row is not a door.
static func meta_for(hud: Node, key: String, nth: int = 0) -> String:
	var metas := metas_for(hud, key)
	return metas[nth] if nth < metas.size() else ""

static func is_door(hud: Node, key: String, nth: int = 0) -> bool:
	return meta_for(hud, key, nth) != ""

## Every door meta the card carries.
static func all_metas(hud: Node) -> Array[String]:
	var out: Array[String] = []
	var markup := _markup(hud)
	var at := markup.find(URL_OPEN + HudDisclosureVocab.DOOR_META_PREFIX)
	while at >= 0:
		var close := markup.find("]", at)
		var meta := markup.substr(at + URL_OPEN.length(), close - at - URL_OPEN.length())
		if not out.has(meta):
			out.append(meta)
		at = markup.find(URL_OPEN + HudDisclosureVocab.DOOR_META_PREFIX, close)
	return out

## Click a door the way the engine does: the label's own `meta_clicked`. `false` when the row is no door.
static func press(hud: Node, key: String, nth: int = 0) -> bool:
	var meta := meta_for(hud, key, nth)
	if meta == "":
		return false
	hud.tile_detail.meta_clicked.emit(meta)
	return true

## The sentence the row shows over its own area: hover it (the label's real `meta_hover_started`), read
## the label's tooltip, un-hover. `""` for a row with nothing to say or no door.
static func hover_text(hud: Node, key: String, nth: int = 0) -> String:
	var meta := meta_for(hud, key, nth)
	if meta == "":
		return ""
	hud.tile_detail.meta_hover_started.emit(meta)
	var text: String = hud.tile_detail.tooltip_text
	hud.tile_detail.meta_hover_ended.emit(meta)
	return text

## The row's standing-summary line (the first line of its hover): `♻ 3 harvesters · +2.74 /turn`.
static func summary_line(hud: Node, key: String, nth: int = 0) -> String:
	return hover_text(hud, key, nth).split("\n")[0]

## The `[cell` opening tag worn by BOTH cells of the row named `key` (a door row), `""` for none. Wash
## claims compare it to `HudStyle.DOOR_*_WASH_HEX`.
static func cell_tags(hud: Node, key: String, nth: int = 0) -> Array[String]:
	var out: Array[String] = []
	var meta := meta_for(hud, key, nth)
	if meta == "":
		return out
	var markup := _markup(hud)
	var at := markup.find(URL_OPEN + meta + "]")
	var seen := 0
	# The key cell's url opens right after its `[cell...]` tag; the value cell's follows `[/cell]`.
	while at >= 0 and seen < 2:
		var tag_open := markup.rfind("[cell", at)
		out.append(markup.substr(tag_open, markup.find("]", tag_open) - tag_open + 1))
		seen += 1
		at = markup.find(URL_OPEN + meta + "]", at + 1)
	return out

## Which door rows (by meta) currently wear the given wash hex (the old palette's; the card re-inks it).
static func washed(hud: Node, wash_hex: String) -> Array[String]:
	var out: Array[String] = []
	for meta in all_metas(hud):
		var markup := _markup(hud)
		if markup.contains("[cell bg=#%s][url=%s]" % [_hex(wash_hex), meta]) and not out.has(meta):
			out.append(meta)
	return out

## The card's own spelling of one of the old palette's hexes.
static func _hex(old: String) -> String:
	return DetailCardLook.recolor_hex(old)

static func _markup(hud: Node) -> String:
	return hud.tile_detail.text

# ---- THE CREW WORDS (`3 work here`, at the end of a row's value) -----------------------------------------------
# Read off the RENDERED markup of one row, never the producer's registry. A row is cut out of the markup from its
# key cell to the end of its mark cell.

const IMG_OPEN := "[img="
const IMG_CLOSE := "[/img]"
const WORKERS_SPRITE_ID := "workers"
const NBSP := "\u00a0"

## The markup of the `nth` row named `key` -- both cells, door or readout. `""` when there is no such row.
static func row_markup(hud: Node, key: String, nth: int = 0) -> String:
	var markup := _markup(hud)
	var starts: Array[int] = []
	for ink in [HudStyle.INK_DIM_HEX, HudStyle.INK_HEX]:
		var needle := "[color=#%s]%s[/color]" % [_hex(ink), key]
		var found := markup.find(needle)
		while found >= 0:
			# An ink-coloured run is a row's name only where it is the underlined link.
			if ink == HudStyle.INK_DIM_HEX or markup.substr(maxi(found - 3, 0), 3) == "[u]":
				starts.append(found)
			found = markup.find(needle, found + needle.length())
	starts.sort()
	if nth >= starts.size():
		return ""
	var at := starts[nth]
	# key, value and mark cells (the land card is a `[table=3]`).
	var end := at
	for _i in range(3):
		end = markup.find("[/cell]", end + 1)
		if end < 0:
			return ""
	return markup.substr(at, end - at)

## The plain text of the row's MARK cell (BBCode tags stripped, spaces trimmed).
static func mark_cell_text(hud: Node, key: String, nth: int = 0) -> String:
	var cells := row_markup(hud, key, nth).split("[/cell]")
	# A card too narrow for a mark column says the crew after the value, in the value's own cell.
	if cells.size() > 1:
		var inline := RegEx.create_from_string("\\d+ works? here.*$").search(_plain(String(cells[1])))
		if inline != null:
			return inline.get_string()
	if cells.size() < 3:
		return ""
	return _plain(String(cells[2]))

static func _plain(source: String) -> String:
	var tail := source.replace(SymbolSprites.bbcode(SymbolSprites.KEY_WARN, SymbolSprites.INLINE_PX,
		HudStyle.WARN), SymbolSprites.WARN_GLYPH)
	# An image's body is its path, not text: cut every `[img…]…[/img]` out before the tags are stripped.
	var img_open := tail.find(IMG_OPEN)
	while img_open >= 0:
		var img_end := tail.find(IMG_CLOSE, img_open)
		if img_end < 0:
			break
		tail = tail.substr(0, img_open) + tail.substr(img_end + IMG_CLOSE.length())
		img_open = tail.find(IMG_OPEN)
	var plain := ""
	var in_tag := false
	for ch in tail:
		if ch == "[":
			in_tag = true
		elif ch == "]":
			in_tag = false
		elif not in_tag:
			plain += ch
	return plain.replace(NBSP, " ").replace("\u0002", "").strip_edges()

## The row's crew words read back: `{count, crewed}`, `{}` where there is no such row.
static func mark_state(hud: Node, key: String, nth: int = 0) -> Dictionary:
	if row_markup(hud, key, nth) == "":
		return {}
	var words := mark_cell_text(hud, key, nth)
	var count := words.to_int() if words.contains(" here") else 0
	return {"count": count, "crewed": count > 0}

## The row's crew count and any warn mark, as one string (`4 ⚠`): the words are asserted to be exactly the
## crew words for that count, so a row that says them wrong reads as `?…`.
static func mark_text(hud: Node, key: String, nth: int = 0) -> String:
	var words := mark_cell_text(hud, key, nth)
	var count := int(mark_state(hud, key, nth).get("count", 0))
	if count <= 0:
		return words
	var said := DetailFormat.crew_words(count).replace(NBSP, " ")
	if not words.begins_with(said):
		return "?" + words
	# The warning word after the count is `mark_cell_text`'s to check.
	var rest := words.trim_prefix(said).trim_prefix(", " + HudSelectionVocab.WARN_WORD_TOO_MANY) \
		.trim_prefix(", " + HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH).strip_edges()
	return str(count) + (" " + rest if rest != "" else "")

## True when the warn glyph is wrapped in the WARN ink.
static func warn_mark_in_warn_ink(hud: Node, key: String, nth: int = 0) -> bool:
	var suffix := HudSelectionVocab.DOOR_WARN_SUFFIX.replace(" ", NBSP)
	var art := SymbolSprites.swap_glyph_hex(suffix, HudStyle.WARN_HEX)
	return row_markup(hud, key, nth).contains("[color=#%s]%s[/color]" % [HudStyle.WARN_HEX, art])

## True when the crew words sit in the row's THIRD cell (the mark column).
static func mark_in_column(hud: Node, key: String, nth: int = 0) -> bool:
	return mark_cell_text(hud, key, nth).contains(" here")

## True when the row's name is underlined, which is what says it opens.
static func underlined(hud: Node, key: String, nth: int = 0) -> bool:
	return is_door(hud, key, nth)

## The card-wide claims every chapter that renders door rows makes: each named door row has its name underlined,
## states a crew in words in the mark column (or nothing), and the card draws no worker figure anywhere.
static func assert_marks(h: Object, label: String, door_keys: Array, aligned: bool = true) -> void:
	for key in door_keys:
		var k := String(key)
		h._assert_hud("%s: door row `%s` has its name underlined" % [label, k], underlined(h._hud, k))
		var count := int(mark_state(h._hud, k).get("count", 0))
		var words := mark_cell_text(h._hud, k)
		h._assert_hud("%s: door row `%s` says its crew in words or says nothing (`%s`)" % [label, k, words],
			words.begins_with(DetailFormat.crew_words(count).replace(NBSP, " ")) if count > 0 else words == "")
		if aligned and count > 0:
			h._assert_hud("%s: door row `%s` says it in the shared mark column" % [label, k],
				mark_in_column(h._hud, k))
	var path := String(HudSprites.SPRITE_PATHS.get(WORKERS_SPRITE_ID, "no-such-mark"))
	h._assert_hud("%s: no row draws the worker figure" % label, not _markup(h._hud).contains(path))
