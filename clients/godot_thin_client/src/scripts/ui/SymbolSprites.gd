extends RefCounted
class_name SymbolSprites

## Bundled PNG art for the HUD's STATE SYMBOLS — the sprite half of the text glyphs that carry a
## STATE through COLOUR rather than through their own picture (`⚠ ⚑ ⚒ ⚔ ★ ⚱`).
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
## the markup reaches the widget (`swap_glyph` for BBCode, `symbol_rect` / `apply_button_icon` for
## Controls, a texture draw on the map canvas) — the same shape as `DetailFormat.rung_badge_markup`.
## A host that cannot hold art (`tooltip_text`, a plain Label mid-sentence) keeps the glyph; the
## bundled Noto Symbols fonts make it render identically on every platform.
##
## Static-only by design (same reasoning as `HudSprites`): a pure lookup with no node state.

const SPRITE_DIR := "res://assets/icons/symbols/"
const KEY_WARN := "warn"
const KEY_FLAG := "flag"
const KEY_CRAFT := "craft"
const KEY_RAID := "raid"
const KEY_STAR := "star"
const KEY_URN := "urn"
## The vitals rows' INFO mark (`VitalsIssues`): a circled `i`, tinted `HudStyle.INFO`. It replaces no text glyph, so it has no `GLYPHS` entry.
const KEY_INFO := "info"
## The Stores tab's cells (#1077): `rain` marks goods wearing out in the open, `give` what a band can spare. Neither replaces a text glyph.
const KEY_RAIN := "rain"
const KEY_GIVE := "give"
## The solid pencil on a rename button. No `GLYPHS` entry: `✎` is never a mark inside a line of text.
const KEY_EDIT := "edit"
const SPRITE_PATHS := {
	KEY_WARN: SPRITE_DIR + "warn.png",
	KEY_FLAG: SPRITE_DIR + "flag.png",
	KEY_CRAFT: SPRITE_DIR + "craft.png",
	KEY_RAID: SPRITE_DIR + "raid.png",
	KEY_STAR: SPRITE_DIR + "star.png",
	KEY_URN: SPRITE_DIR + "urn.png",
	KEY_INFO: SPRITE_DIR + "info.png",
	KEY_RAIN: SPRITE_DIR + "rain.png",
	KEY_GIVE: SPRITE_DIR + "give.png",
	KEY_EDIT: SPRITE_DIR + "edit.png",
}

## The text glyph each symbol replaces — the render-time swap's needle. `warn`, `flag` and `craft` read
## their vocabulary's own const (the one home of the mark); `star` and `urn` are spelled where their
## consts live in classes this leaf must not load (`HudSelectionVocab.HELD_TIER_MARKS`,
## `BandOverlayRenderer.ANCESTORS_GLYPH`), and the `symbol_fonts` chapter asserts the spellings agree.
## `raid` has no other home: this table is where its glyph is spelled.
const GLYPHS := {
	KEY_WARN: HudSelectionVocab.RUNG_HAZARD_GLYPH,
	KEY_FLAG: HudSelectionVocab.RUNG_FOREIGN_MARK,
	KEY_CRAFT: HudSelectionVocab.SOURCE_CREW_MARK,
	KEY_RAID: "⚔",
	KEY_STAR: "★",
	KEY_URN: "⚱",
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

## The text glyph a key's art replaces, or `""` for an unknown key.
static func glyph_for(key: String) -> String:
	return String(GLYPHS.get(key, ""))

## The family key whose glyph is `glyph`, or `""`.
static func key_for_glyph(glyph: String) -> String:
	for key in GLYPHS:
		if String(GLYPHS[key]) == glyph:
			return String(key)
	return ""

## The family key whose texture is `tex`, or `""` — how a harness reads a drawn `TextureRect` back.
static func key_for_texture(tex: Texture2D) -> String:
	if tex == null:
		return ""
	for key in SPRITE_PATHS:
		if for_symbol(String(key)) == tex:
			return String(key)
	return ""

## True when `tex` is one of the family's textures — how a host that was handed a bare `Texture2D` (an
## action descriptor's sprite) knows to tint it.
static func is_symbol_texture(tex: Texture2D) -> bool:
	return key_for_texture(tex) != ""

## `[img=PXxPX color=#RRGGBBAA]path[/img]` for a RichTextLabel host, or `""` on a miss so the caller
## falls back to the glyph. `color` is the tint the glyph's run had.
static func bbcode(key: String, px: int, color: Color) -> String:
	if for_symbol(key) == null:
		return ""
	return "[img=%dx%d color=#%s]%s[/img]" % [px, px, color.to_html(true), SPRITE_PATHS[key]]

## `text` with every family glyph (`⚠ ⚑ ⚒ ⚔ ★ ⚱`) replaced by its tinted art — the render-time swap
## for a BBCode run. Returns `text` unchanged when no glyph is in it; a glyph whose art is missing
## keeps its text.
static func swap_glyph(text: String, color: Color, px: int = INLINE_PX) -> String:
	var out := text
	for key in GLYPHS:
		var glyph := String(GLYPHS[key])
		if not out.contains(glyph):
			continue
		# A glyph the model string already wraps in its OWN colour run (`[color=#9b7bd4]⚱[/color]`, the
		# Beliefs mark) keeps that colour: the art takes the wrapper's tint, not the surrounding row's.
		var own := RegEx.create_from_string("\\[color=#([0-9a-fA-F]{6,8})\\]%s\\[/color\\]" % glyph)
		for found in own.search_all(out):
			var tinted := bbcode(String(key), px, Color.html("#" + found.get_string(1)))
			if tinted != "":
				out = out.replace(found.get_string(0), tinted)
		var img := bbcode(String(key), px, color)
		if img != "" and out.contains(glyph):
			out = out.replace(glyph, img)
	return out

## Same swap for a run whose colour is already a hex string (`HudStyle.WARN_HEX` and friends).
static func swap_glyph_hex(text: String, hex: String, px: int = INLINE_PX) -> String:
	return swap_glyph(text, Color.html("#" + hex), px)

## A TextureRect holding the tinted art for `key`, sized `px` square, or `null` when the art is missing
## (the caller then keeps its glyph text). For a Control host where the glyph LEADS or STANDS ALONE.
static func symbol_rect(key: String, px: int, color: Color) -> TextureRect:
	var tex := for_symbol(key)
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

## `symbol_rect` for the warning art.
static func warn_rect(px: int, color: Color) -> TextureRect:
	return symbol_rect(KEY_WARN, px, color)

## A Button's icon face: the `key` art (warn by default) as `btn.icon`, capped at `px`, in `color` for
## every state. Returns false (nothing touched) when the art is missing.
static func apply_button_icon(btn: Button, px: int, color: Color, key: String = KEY_WARN) -> bool:
	var tex := for_symbol(key)
	if tex == null:
		return false
	btn.icon = tex
	btn.add_theme_constant_override("icon_max_width", px)
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color",
			"icon_focus_color", "icon_hover_pressed_color", "icon_disabled_color"]:
		btn.add_theme_color_override(state, color)
	return true
