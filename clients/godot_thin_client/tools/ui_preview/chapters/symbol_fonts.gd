extends RefCounted

## The bundled symbol fonts (`SymbolFonts`): every symbol the HUD draws must be covered by the default
## font or one of the three bundled fallbacks, so none is left to the OS (whose face differs per
## platform and may be a colour emoji that ignores the tint). One chapter of the `ui_preview` walk;
## see `.claude/rules/client/sprites-widgets.md` → "Bundled symbol fonts".
##
## The guard is `has_char` along the chain; the frame is a strip of the symbols at HUD sizes, plain
## and tinted, for the eye to confirm flat single-colour marks.

## Checkpoints owed: three coverage assertions + one idempotence claim + one frame.
const EXPECTED_CHECKPOINTS := 5

const SYMBOLS2 := ["⌖", "■", "□", "▣", "▦", "▪", "▮", "▯", "▰", "▱", "▲", "▴", "▶", "▸", "▼", "▽",
	"▾", "◀", "◄", "◆", "◇", "◈", "○", "◎", "●", "◐", "◔", "◦", "◧", "★", "☰", "⚠", "⛏", "✉", "✎",
	"✓", "✔", "✕", "✦", "❋", "❖", "➜", "➤", "⬆", "☠"]
const MATH := ["←", "↑", "→", "↔", "↩", "↳", "⇄", "⇊", "⊘", "⋯", "⌂", "─", "█", "░"]
const SYMBOLS := ["⌃", "ⓘ", "♻", "⚑", "⚒", "⚓", "⚔", "⚙", "⚱", "⛺"]

## HUD text sizes the strip is drawn at, and the tints sampled (plain, WARN, SIGNAL).
const STRIP_SIZES := [16, 24]
const STRIP_BG := Color(0.05, 0.07, 0.08, 1.0)
## Above every docked HUD surface (`Main.HUD_LAYER` 101 … `OverlayPicker.POPOVER_CANVAS_LAYER` 105).
const STRIP_LAYER := 120
const STRIP_MARGIN := 12.0
## Symbols per strip row.
const STRIP_ROW_LEN := 22
const HIGHLIGHT_ROW := "⚠ ★ ⚑ ⚒ ⚔ ⚱ " + MapView.EXPEDITION_STATION_GLYPH + " " + "⛺" + SymbolFonts.TEXT_PRESENTATION

var h


func run(harness) -> void:
	h = harness
	var base: Font = ThemeDB.fallback_font
	h._assert_hud("symbol fonts — Symbols2 group covered",
		SymbolFonts.uncovered(base, SYMBOLS2).is_empty())
	h._assert_hud("symbol fonts — Math group covered", SymbolFonts.uncovered(base, MATH).is_empty())
	h._assert_hud("symbol fonts — Symbols group covered",
		SymbolFonts.uncovered(base, SYMBOLS).is_empty())
	var before: int = base.fallbacks.size()
	SymbolFonts.install()
	h._assert_hud("symbol fonts — install() is idempotent", base.fallbacks.size() == before)

	var layer := CanvasLayer.new()
	layer.layer = STRIP_LAYER
	h.add_child(layer)
	var bg := ColorRect.new()
	bg.color = STRIP_BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	var box := VBoxContainer.new()
	box.position = Vector2(STRIP_MARGIN, STRIP_MARGIN)
	bg.add_child(box)
	var all: Array = SYMBOLS2 + MATH + SYMBOLS
	var tints := [Color.WHITE, HudStyle.WARN, HudStyle.SIGNAL]
	for size in STRIP_SIZES:
		for tint in tints:
			for start in range(0, all.size(), STRIP_ROW_LEN):
				box.add_child(_row("".join(PackedStringArray(all.slice(start, start + STRIP_ROW_LEN))),
					size, tint))
	box.add_child(_row(HIGHLIGHT_ROW, STRIP_SIZES[1], HudStyle.WARN))
	await h._settle()
	await h._save("symbol_fonts")
	layer.queue_free()


func _row(text: String, size: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", tint)
	return label
