class_name RegardFace
extends Control

## **ONE PEOPLE'S REGARD, DRAWN AS A FACE** (#844): the Peoples row's pair of faces (theirs, then ours) and the Shared sites
## card's, built from ONE spec so the two can never differ. A disc about `DISC_RADIUS * 2` px filled in the colour of the people
## WHOSE feeling it is (theirs in theirs, ours in ours), its features in a dark ink; the expression is the goodwill word
## (wary: half-closed lids and a small frown, neutral: a flat mouth, friendly: a smile). A feeling we have not heard is an
## outlined disc with `?` and no fill.
##
## **THE RING** a little outside the disc is that people's trust in the OTHER's word: trusted a full gold ring, doubted a broken
## ring in `DANGER` (solid against broken is the difference, so it never rests on colour alone), untested none. Its room is
## always reserved, so the faces line up down a list. THEIR face carries what they think of OUR word (the `known` row's word),
## OUR face what we think of THEIR word (the `own` row's).
##
## A spec is `{people, color, mood, ring, tip, side}`; `specs` builds the pair for a people from the labor model. Drawn with
## `_draw` primitives, so it is crisp at any interface scale. The hover is the spec's `tip`, one fact a line.

const SIDE_THEIRS := "known"
const SIDE_OURS := "own"
const MOOD_UNKNOWN := ""
const RING_NONE := ""
const RING_TRUSTED := "trusted"
const RING_DOUBTED := "doubted"

## All in game px at the disc's radius: the features scale with it.
const DISC_RADIUS := 10.0
const RING_GAP := 3.4
const RING_WIDTH_TRUSTED := 1.9
const RING_WIDTH_DOUBTED := 2.1
const OUTLINE_WIDTH := 1.2
const OUTLINE_ALPHA := 0.6
const MARK_ALPHA := 0.8
const MARK_FONT_SIZE := 13
const MARK_BASELINE := 4.4
const FEATURE_WIDTH := 1.6
const LID_WIDTH := 1.3
const EYE_X := 3.4
const EYE_Y := -2.2
const EYE_RADIUS := 1.35
const LID_HALF := 2.0
const LID_LINE_HALF := 2.3
const LID_TOP := 2.0
const LID_BOTTOM := 0.2
const LID_LINE_Y := 0.5
const SMILE_CENTRE_Y := 1.2
const SMILE_RADIUS := 4.9
const SMILE_FROM_DEGREES := 25.0
const SMILE_TO_DEGREES := 155.0
const FLAT_HALF := 3.8
const FLAT_Y := 3.8
const FROWN_CENTRE_Y := 6.0
const FROWN_RADIUS := 4.4
const FROWN_FROM_DEGREES := 205.0
const FROWN_TO_DEGREES := 335.0
const BROKEN_STEP_DEGREES := 60.0
const BROKEN_OFFSET_DEGREES := 8.0
const BROKEN_SPAN_DEGREES := 36.0
const ARC_POINTS := 48
const PAD := 1.0
## Dark enough to read on the lightest colour the game gives a people, and on the darkest.
const FEATURE_INK := Color(0.055, 0.039, 0.027, 1.0)
const RING_TRUSTED_COLOR := Color(0.957, 0.808, 0.408, 1.0)

var _spec: Dictionary = {}


## The size every face takes, ring room included.
static func box_size() -> Vector2:
	var side := 2.0 * (DISC_RADIUS + RING_GAP + RING_WIDTH_DOUBTED * 0.5 + PAD)
	return Vector2(side, side)


static func build(spec: Dictionary) -> RegardFace:
	var face := RegardFace.new()
	face._spec = spec
	face.custom_minimum_size = box_size()
	face.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	face.mouse_filter = Control.MOUSE_FILTER_STOP
	face.tooltip_text = String(spec.get("tip", ""))
	face.set_meta(HudDealingsVocab.PEOPLE_GOODWILL_META, String(spec.get("side", "")))
	return face


func spec() -> Dictionary:
	return _spec


## The pair for `faction` -- `{known: theirs, own: ours}` -- or `{}` before the sim has published the word cuts.
## **A MISSING `own` ROW IS A TOTAL OF ZERO**: the sim publishes it only once something has moved it, so no row reads
## through the cuts (neutral) and says nothing has moved it. A missing `known` row is different: it is how THEY feel, which
## we know only from what they have told us, so it is not heard.
static func specs(band_labor: HudBandLaborState, faction: int) -> Dictionary:
	var cuts := band_labor.goodwill_cuts()
	if HudDealingsVocab.goodwill_word(0.0, cuts) == "":
		return {}
	var people := FactionMark.faction_name(faction)
	var theirs := _theirs(band_labor.goodwill_row(SIDE_THEIRS, faction), cuts, faction, people)
	var ours := _ours(band_labor.goodwill_row(SIDE_OURS, faction), cuts, people)
	return {SIDE_THEIRS: theirs, SIDE_OURS: ours}


static func _theirs(row: Dictionary, cuts: Dictionary, faction: int, people: String) -> Dictionary:
	var spec := {"people": faction, "color": WarnOffPlaces.people_color(faction), "side": SIDE_THEIRS}
	if row.is_empty():
		spec["mood"] = MOOD_UNKNOWN
		spec["ring"] = RING_NONE
		spec["tip"] = HudDealingsVocab.THEY_UNKNOWN_TIP
		return spec
	var word := HudDealingsVocab.goodwill_word(float(row.get("total", 0.0)), cuts)
	spec["mood"] = word
	spec["ring"] = _ring_of(row, cuts)
	var lines := PackedStringArray([HudDealingsVocab.THEY_FEEL_FORMAT[word] % people])
	lines.append_array(HudDealingsVocab.reason_lines(row))
	lines.append(HudDealingsVocab.THEY_HEARD_FORMAT % int(row.get("reported_turn", 0)))
	lines.append_array(_word_lines(row, cuts, true))
	spec["tip"] = "\n".join(lines)
	return spec


static func _ours(row: Dictionary, cuts: Dictionary, people: String) -> Dictionary:
	var spec := {"people": HudConst.PLAYER_FACTION_ID, "color": WarnOffPlaces.people_color(HudConst.PLAYER_FACTION_ID),
		"side": SIDE_OURS}
	var word := HudDealingsVocab.goodwill_word(float(row.get("total", 0.0)), cuts)
	spec["mood"] = word
	spec["ring"] = _ring_of(row, cuts) if not row.is_empty() else RING_NONE
	var lines := PackedStringArray([HudDealingsVocab.WE_FEEL_FORMAT[word] % people])
	var reasons := HudDealingsVocab.reason_lines(row)
	if reasons.is_empty():
		lines.append(HudDealingsVocab.GOODWILL_REASONS_NONE)
	else:
		lines.append_array(reasons)
	lines.append_array(_word_lines(row, cuts, false))
	spec["tip"] = "\n".join(lines)
	return spec


## `trusted`, `doubted` or none, from the row's word total against the published cuts.
static func _ring_of(row: Dictionary, cuts: Dictionary) -> String:
	match HudDealingsVocab.word_word(float(row.get("word_total", 0.0)), cuts):
		HudDealingsVocab.WORD_TRUSTED:
			return RING_TRUSTED
		HudDealingsVocab.WORD_DOUBTED:
			return RING_DOUBTED
	return RING_NONE


## The word's lines: what it says of promises on this side and why, only when it is not `untested`.
static func _word_lines(row: Dictionary, cuts: Dictionary, theirs: bool) -> PackedStringArray:
	var lines := PackedStringArray()
	var ring := _ring_of(row, cuts) if not row.is_empty() else RING_NONE
	if ring == RING_NONE:
		return lines
	var table: Dictionary = HudDealingsVocab.THEY_WORD_LINES if theirs else HudDealingsVocab.WE_WORD_LINES
	lines.append(String(table[ring]))
	lines.append_array(HudDealingsVocab.word_reason_lines(row))
	return lines


func _draw() -> void:
	var centre := size * 0.5
	var color: Color = _spec.get("color", Color.WHITE)
	var mood := String(_spec.get("mood", MOOD_UNKNOWN))
	if mood == MOOD_UNKNOWN:
		var faded := Color(color, OUTLINE_ALPHA)
		draw_arc(centre, DISC_RADIUS, 0.0, TAU, ARC_POINTS, faded, OUTLINE_WIDTH, true)
		var font := get_theme_default_font()
		draw_string(font, centre + Vector2(-DISC_RADIUS, MARK_BASELINE), HudDealingsVocab.UNKNOWN_MARK,
			HORIZONTAL_ALIGNMENT_CENTER, DISC_RADIUS * 2.0, MARK_FONT_SIZE, Color(color, MARK_ALPHA))
		return
	draw_circle(centre, DISC_RADIUS, color, true, -1.0, true)
	_draw_eyes(centre, color, mood == HudDealingsVocab.WORD_WARY)
	_draw_mouth(centre, mood)
	_draw_ring(centre, String(_spec.get("ring", RING_NONE)))


func _draw_eyes(centre: Vector2, disc: Color, lidded: bool) -> void:
	for side in [-1.0, 1.0]:
		var eye := centre + Vector2(side * EYE_X, EYE_Y)
		draw_circle(eye, EYE_RADIUS, FEATURE_INK, true, -1.0, true)
		if lidded:
			draw_rect(Rect2(eye + Vector2(-LID_HALF, -LID_TOP), Vector2(LID_HALF * 2.0, LID_TOP - LID_BOTTOM)), disc)
			draw_line(eye + Vector2(-LID_LINE_HALF, -LID_LINE_Y), eye + Vector2(LID_LINE_HALF, -LID_LINE_Y),
				FEATURE_INK, LID_WIDTH, true)


func _draw_mouth(centre: Vector2, mood: String) -> void:
	match mood:
		HudDealingsVocab.WORD_FRIENDLY:
			draw_arc(centre + Vector2(0.0, SMILE_CENTRE_Y), SMILE_RADIUS, deg_to_rad(SMILE_FROM_DEGREES),
				deg_to_rad(SMILE_TO_DEGREES), ARC_POINTS, FEATURE_INK, FEATURE_WIDTH, true)
		HudDealingsVocab.WORD_WARY:
			draw_arc(centre + Vector2(0.0, FROWN_CENTRE_Y), FROWN_RADIUS, deg_to_rad(FROWN_FROM_DEGREES),
				deg_to_rad(FROWN_TO_DEGREES), ARC_POINTS, FEATURE_INK, FEATURE_WIDTH, true)
		_:
			draw_line(centre + Vector2(-FLAT_HALF, FLAT_Y), centre + Vector2(FLAT_HALF, FLAT_Y), FEATURE_INK,
				FEATURE_WIDTH, true)


func _draw_ring(centre: Vector2, ring: String) -> void:
	var radius := DISC_RADIUS + RING_GAP
	if ring == RING_TRUSTED:
		draw_arc(centre, radius, 0.0, TAU, ARC_POINTS, RING_TRUSTED_COLOR, RING_WIDTH_TRUSTED, true)
	elif ring == RING_DOUBTED:
		var start := 0.0
		while start < 360.0:
			draw_arc(centre, radius, deg_to_rad(start + BROKEN_OFFSET_DEGREES),
				deg_to_rad(start + BROKEN_OFFSET_DEGREES + BROKEN_SPAN_DEGREES), ARC_POINTS, HudStyle.DANGER,
				RING_WIDTH_DOUBTED, true)
			start += BROKEN_STEP_DEGREES
