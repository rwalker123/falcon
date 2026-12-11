extends RefCounted
class_name SymbolSprites

## Bundled PNG art for the HUD's STATE SYMBOLS — the sprite half of the text glyphs that carry a
## STATE through COLOUR rather than through their own picture (today the `⚠` warning).
##
## ⛔ **THIS FAMILY IS THE OPPOSITE OF THE MARKER FAMILIES ON ONE POINT.** Every marker file is drawn
## in colour and shipped untinted (`HudSprites`, `FaunaSprites`, …): the picture is the meaning. A
## symbol is ONE FLAT WHITE TONE, transparent, with the glyph's inner detail cut out as a hole, and
## it is TINTED IN CODE with the colour the glyph it replaces wore (`HudStyle.WARN`, `DANGER`, …) —
## state rides the tint exactly as it rode the text colour. Never bake a colour into the PNG.
##
## ⛔ **THE GLYPH STAYS IN THE MODEL STRINGS.** `HudSelectionVocab.RUNG_HAZARD_GLYPH` is a needle:
## tint rules (`DetailFormat.rung_value_hex`, …) decide colour by finding it in a composed value, and
## harness assertions look for it. So the swap to art happens at RENDER time, as the last step before
## the markup reaches the widget (`swap_glyph` for BBCode, `warn_rect` / `apply_button_icon` for
## Controls, a texture draw on the map canvas) — the same shape as `DetailFormat.rung_badge_markup`.
## A host that cannot hold art (`tooltip_text`, a plain Label mid-sentence) keeps the glyph; the
## bundled Noto Symbols fonts make it render identically on every platform.
##
## Static-only by design (same reasoning as `HudSprites`): a pure lookup with no node state.

const SPRITE_DIR := "res://assets/icons/symbols/"
const KEY_WARN := "warn"
const SPRITE_PATHS := {
	KEY_WARN: SPRITE_DIR + "warn.png",
}

## The text glyph the `warn` art replaces — the one home is the hazard vocabulary's needle.
const WARN_GLYPH := HudSelectionVocab.RUNG_HAZARD_GLYPH

## Side, in px, of the art where it stands in a run of body text (a detail row, a chip, a note). The
## HUD body face is 12-13px and the glyph's box overshoots the cap height, so the art takes a size
## just over the text rather than the full line.
const INLINE_PX := 14
## Gap, in px, between an attached mark and the text beside it.
const MARK_GAP_PX := 3

## Bundled sprite for a symbol key, or `null` on a miss — the caller then keeps its text glyph.
static func for_symbol(key: String) -> Texture2D:
	if key == "" or not SPRITE_PATHS.has(key):
		return null
	return IconSprites.texture_for(String(SPRITE_PATHS[key]))

## `[img=PXxPX color=#RRGGBBAA]path[/img]` for a RichTextLabel host, or `""` on a miss so the caller
## falls back to the glyph. `color` is the tint the glyph's run had.
static func bbcode(key: String, px: int, color: Color) -> String:
	if for_symbol(key) == null:
		return ""
	return "[img=%dx%d color=#%s]%s[/img]" % [px, px, color.to_html(true), SPRITE_PATHS[key]]

## `text` with every `⚠` replaced by the tinted art — the render-time swap for a BBCode run. Returns
## `text` unchanged when the art is missing or there is no glyph in it.
static func swap_glyph(text: String, color: Color, px: int = INLINE_PX) -> String:
	if not text.contains(WARN_GLYPH):
		return text
	var img := bbcode(KEY_WARN, px, color)
	if img == "":
		return text
	return text.replace(WARN_GLYPH, img)

## Same swap for a run whose colour is already a hex string (`HudStyle.WARN_HEX` and friends).
static func swap_glyph_hex(text: String, hex: String, px: int = INLINE_PX) -> String:
	return swap_glyph(text, Color.html("#" + hex), px)

## A TextureRect holding the tinted warn art, sized `px` square, or `null` when the art is missing
## (the caller then keeps its glyph text). For a Control host where the glyph LEADS or STANDS ALONE.
static func warn_rect(px: int, color: Color) -> TextureRect:
	var tex := for_symbol(KEY_WARN)
	if tex == null:
		return null
	var rect := TextureRect.new()
	rect.texture = tex
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = Vector2(px, px)
	rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.modulate = color
	return rect

## A Button's icon face: the warn art as `btn.icon`, capped at `px`, in `color` for every state.
## Returns false (nothing touched) when the art is missing.
static func apply_button_icon(btn: Button, px: int, color: Color) -> bool:
	var tex := for_symbol(KEY_WARN)
	if tex == null:
		return false
	btn.icon = tex
	btn.add_theme_constant_override("icon_max_width", px)
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_focus_color", "icon_hover_pressed_color", "icon_disabled_color"]:
		btn.add_theme_color_override(state, color)
	return true
