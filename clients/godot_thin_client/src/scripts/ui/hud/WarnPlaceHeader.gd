class_name WarnPlaceHeader
extends RefCounted

## **A PLACE'S HEADING, ONE BUILDER FOR EVERY SCREEN THAT NAMES ONE** (#844): its art at `HudWarnVocab.ICON_BOX` beside its
## name, and under it where it lies (`3 hexes east of Millstone`). The "Shared sites" screen heads the place it shows with
## this, and so does the card an incoming demand or stay offer opens, so the two can never read differently. All-`static`.
## A place is a `WarnOffPlaces` place: `{name, mark, species, x, y, near}`.

const NODE_HEADER := "WarnPlaceHeader"
const NODE_ICON := "WarnPlaceIcon"
const NODE_NAME := "WarnPlaceName"
const NODE_NEAREST := "WarnNearest"


## The icon at the left of the name.
static func header(place: Dictionary) -> HBoxContainer:
	var head := HBoxContainer.new()
	head.name = NODE_HEADER
	head.add_theme_constant_override("separation", HudWarnVocab.HEADER_GAP * 2)
	var icon := place_icon(place)
	icon.name = NODE_ICON
	head.add_child(icon)
	var lines := VBoxContainer.new()
	lines.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lines.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lines.add_theme_constant_override("separation", 0)
	head.add_child(lines)
	var name_label := text_label(String(place.get("name", "")), HudWarnVocab.PLACE_NAME_FONT_SIZE, HudStyle.INK)
	name_label.name = NODE_NAME
	name_label.clip_text = true
	lines.add_child(name_label)
	return head


## The dim wrapped line under the header.
static func nearest_label(text: String) -> Label:
	var label := text_label(text, HudWarnVocab.BODY_FONT_SIZE, HudStyle.INK_DIM)
	label.name = NODE_NEAREST
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## The place's own art: a herd by its species, anything else by its mark; the client's glyph where it has no art.
static func place_icon(place: Dictionary) -> Control:
	var box := HudWarnVocab.ICON_BOX
	var species := String(place.get("species", ""))
	var texture: Texture2D = null
	var glyph := ""
	if species != "":
		texture = FaunaSprites.for_herd(species)
		glyph = FoodIcons.for_herd(species)
	if texture == null:
		texture = HudSprites.for_mark_optional(String(place.get("mark", "")))
	var control := HudWidgets.build_marker_icon(texture, glyph, box, HudWarnVocab.BODY_FONT_SIZE)
	control.custom_minimum_size = Vector2(box, box)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return control


static func text_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	return label


## "3 hexes west of Duskmere": the line under the place, or "Out of sight" when its hex is unknown.
static func nearest_words(place: Dictionary) -> String:
	var near: Dictionary = place.get("near", {})
	if int(place["x"]) < 0 or near.is_empty():
		return HudWarnVocab.NEAREST_OUT_OF_SIGHT
	var distance := int(near["distance"])
	if distance == 0:
		return HudWarnVocab.NEAREST_HERE_FORMAT % String(near["name"])
	if distance == 1:
		return HudWarnVocab.NEAREST_ONE_FORMAT % [String(near["bearing"]), String(near["name"])]
	return HudWarnVocab.NEAREST_FORMAT % [distance, String(near["bearing"]), String(near["name"])]
