class_name SymbolFonts
extends RefCounted

## Bundles three monochrome OFL symbol fonts as FALLBACKS of the default font, so every symbol the
## HUD uses (⚠ ★ ▼ ▦ ◎ ✕ ⚑ ⚒ ⚔ → ⇄ …) draws identically on every platform and always takes the
## font colour. Without them Godot's built-in font (Open Sans) lacks the glyphs and the OS picks a
## fallback — Apple Symbols / Apple Color Emoji / Segoe — whose look differs per platform and whose
## COLOUR-emoji faces ignore the tint. See `.claude/rules/client/sprites-widgets.md` → "Bundled symbol fonts".
##
## Order is the lookup order: the default font's own glyphs first (Latin is unchanged), then these,
## then the system fallback. Pictographic emoji not covered here (🦌 🌾 💀 …) still go to the system.

const SYMBOLS2_PATH := "res://assets/fonts/NotoSansSymbols2-Regular.ttf"
const MATH_PATH := "res://assets/fonts/NotoSansMath-Regular.ttf"
const SYMBOLS_PATH := "res://assets/fonts/NotoSansSymbols-Regular.ttf"

## VARIATION SELECTOR-15 (text presentation). A character with the Unicode property
## Emoji_Presentation=Yes (⚓ ⛺, and the pictographs 🐟 📦 🔒 …) is routed by the text server to the
## SYSTEM colour-emoji font even when a bundled font carries the glyph — and a text-default symbol
## ADJACENT to one (⚔ ⚱ after ⚓) is pulled into the same colour run. Appending this selector makes the
## text server use the bundled monochrome glyph, which takes the label's ink. Any client-owned string
## that wants a flat ⚓ or ⛺ must end in it.
const TEXT_PRESENTATION := "\uFE0E"

## Fallback order, most-used coverage first.
const FALLBACK_PATHS: Array[String] = [SYMBOLS2_PATH, MATH_PATH, SYMBOLS_PATH]


## Idempotent: a font already in a target's `fallbacks` is not appended again, so a scene reload
## (`GameLaunch.apply_theme_now`) or a second caller never stacks duplicates.
static func install() -> void:
	# `fallback_font` is what map `draw_string` paths use; the default theme's `default_font` is what
	# un-themed Controls resolve. Installed on both (deduped when they are the same object).
	var targets: Array[Font] = []
	if ThemeDB.fallback_font != null:
		targets.append(ThemeDB.fallback_font)
	var default_theme: Theme = ThemeDB.get_default_theme()
	if default_theme != null and default_theme.default_font != null \
			and not targets.has(default_theme.default_font):
		targets.append(default_theme.default_font)
	for target in targets:
		add_to(target)


## Append the bundled symbol fonts to `target`'s own fallbacks. A font loaded from a file does not
## inherit the default font's chain, so every font the client brings in goes through here.
static func add_to(target: Font) -> void:
	var chain: Array[Font] = target.fallbacks.duplicate()
	for path in FALLBACK_PATHS:
		var font: Font = load(path) as Font
		if font == null:
			push_error("SymbolFonts: could not load %s" % path)
			continue
		if not chain.has(font):
			chain.append(font)
	target.fallbacks = chain


## Every glyph in `symbols` that neither `base` nor a bundled fallback covers (empty = all covered).
static func uncovered(base: Font, symbols: Array) -> Array:
	var missing: Array = []
	for symbol in symbols:
		var ch: int = String(symbol).unicode_at(0)
		var found: bool = base != null and base.has_char(ch)
		for path in FALLBACK_PATHS:
			if found:
				break
			var font: Font = load(path) as Font
			found = font != null and font.has_char(ch)
		if not found:
			missing.append(symbol)
	return missing
