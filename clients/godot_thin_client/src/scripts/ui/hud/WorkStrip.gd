class_name WorkStrip
extends RefCounted

## **A source's rung, warnings and crew, read off its row**: `model_from_row` is the one model, from the row
## vocabulary `BandPanelController` fills, that a job reads (`JobController`); `build_chip` and `fill_layer`
## draw the button that fills as a build goes.
##
## - **THE LADDER SLOT** is `⌃` + the next rung's verb glyph while a rung is on offer, and the same button
##   fills to the build's progress while one is in flight (face: verb glyph + percent). A stalled build is
##   that chip with the "no spare hands" hover. Pressing it opens the rung card.
## - **`⚠` IS ONE MARK** with one producer, the sim's flags; nothing here derives a warning.
## - **THE CREW** is the sim's four-way split (keepers, builders, hands with a kit, bare hands).

## ---- the strip model's keys ---------------------------------------------------------------------
const M_RUNG_MARK := "rung_mark"
const M_RUNG_TIP := "rung_tip"
## The standing-rung mark's `HudSprites` mark id ('' = the text glyph is the mark).
const M_RUNG_ART := "rung_art"
const M_RING_OFFERED := "ring_offered"
const M_LADDER_KIND := "ladder_kind"
const M_LADDER_GLYPH := "ladder_glyph"
## The ladder chip's `HudSprites` mark id ('' = the text glyph is the face), set by a row whose rung has art.
const M_LADDER_MARK := "ladder_mark"
const M_LADDER_PROGRESS := "ladder_progress"
const M_LADDER_TIP := "ladder_tip"
const M_FLOOR_GLYPH := "floor_glyph"
const M_FLOOR_TIP := "floor_tip"
const M_WARN_LINES := "warn_lines"
const M_INFO_TIP := "info_tip"
const M_KEEPERS := "keepers"
const M_BUILDERS := "builders"
const M_KITTED := "kitted"
const M_BARE := "bare"
const M_HOLD := "hold"
const M_KIT_NAMES := "kit_names"
const M_CREW := "crew"
const M_NEED_ROW := "need_row"
const M_NEED_CREW := "need_crew"
const M_LENT := "lent"
const M_ROW := "row"
const M_HANDS_TO_BENCH := "hands_to_bench"

## The row-vocabulary keys the strip reads for the site's build crew: the wire's `builders_staffed` and the
## hover composed from it.
const ROW_BUILDERS_KEY := "builders_staffed"
const ROW_BUILD_TIP_KEY := "build_tip"
const ROW_KIT_NOTE_KEY := "kit_note"
## The build in flight is a repair of a rung that slipped (`SourceForecast.build_is_repair`).
const ROW_REPAIR_KEY := "building_repair"
const M_LADDER_REPAIR := "ladder_repair"
## Whether a build is DECLARED on the source (absent reads as declared). A part-built rung nobody ordered is not being built.
const ROW_DECLARED_KEY := "building_declared"
const M_LADDER_DECLARED := "ladder_declared"

## The ladder slot's three kinds, the `WORK_ROW_BUILD_KIND_*` words.
const LADDER_NONE := HudWorkVocab.WORK_ROW_BUILD_KIND_NONE
const LADDER_OFFER := HudWorkVocab.WORK_ROW_BUILD_KIND_OFFER
const LADDER_BUILDING := HudWorkVocab.WORK_ROW_BUILD_KIND_BUILDING
const LADDER_STALLED := HudWorkVocab.WORK_ROW_BUILD_KIND_STALLED

## **A BUILD'S PHASE — THE ONE DECISION THE CHIP'S BORDER AND ITS HOVER BOTH READ.** A declared build is
## worked by its own site's crew (`docs/plan_labor_at_scale.md` → "Builds join the site's crew"), so there are
## two phases and the sim's `builders_staffed` on the row picks between them. `stalled`: nobody is on this
## build (amber border; the hover says every worker is busy on a work row). `building`: at least one
## builder is on it.
const PHASE_STALLED := "stalled"
const PHASE_BUILDING := "building"

static func build_phase(row: Dictionary) -> String:
    return PHASE_BUILDING if int(row.get(ROW_BUILDERS_KEY, 0)) > 0 else PHASE_STALLED

## **THE STRIP MODEL FOR ONE ROW.** `row` is the row-vocabulary dictionary the Work tab's producers
## fill (`BandPanelController._work_source_model` and its extract / tile / improvement siblings). It
## carries the site's own `builders_staffed` and the hover the producers composed from the wire row
## (`build_tip`, `DetailFormat.build_crew_tooltip`).
static func model_from_row(row: Dictionary) -> Dictionary:
    var builders := maxi(int(row.get(ROW_BUILDERS_KEY, 0)), 0)
    var keepers := int(row.get("keepers_staffed", 0))
    var kitted := int(row.get("kitted_staffed", 0))
    var bare := int(row.get("bare_staffed", 0))
    var workers := int(row.get("workers", 0))
    var building_glyph := String(row.get("building_glyph", ""))
    var ready_glyph := String(row.get("ready_glyph", ""))
    var progress := clampf(float(row.get("building_progress", 0.0)), 0.0, 1.0)
    var kind := LADDER_NONE
    var glyph := ""
    var mark := ""
    var tip := ""
    if building_glyph != "":
        glyph = building_glyph
        mark = String(row.get("building_sprite", ""))
        kind = LADDER_STALLED if build_phase(row) == PHASE_STALLED else LADDER_BUILDING
        tip = String(row.get(ROW_BUILD_TIP_KEY, ""))
    elif ready_glyph != "":
        kind = LADDER_OFFER
        glyph = ready_glyph
        mark = String(row.get("ready_sprite", ""))
        tip = HudWorkVocab.WORK_STRIP_OFFER_TIP
    var rung_tip := String(row.get("rung_tooltip", ""))
    if bool(row.get("ring_in_flight", false)):
        rung_tip = HudWorkVocab.WORK_ROW_RING_BUILDING_TOOLTIP_FORMAT % HudFormat.progress_percent(
            float(row.get("ring_progress", 0.0)))
    var floor_glyph := ""
    var floor_tip := ""
    if row.has("floor") and String(row.get("kind", "")) in [
            SourceForecast.LABOR_KIND_FORAGE, SourceForecast.LABOR_KIND_HUNT]:
        var floor := float(row.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))
        floor_glyph = FoodIcons.for_floor_zone(SourceForecast.floor_zone(floor))
        floor_tip = HudFormat.floor_hint(floor, String(row.get("kind", "")))
    # THE ONE ⚠ AND THE ⓘ: the sim's flags, as sentences the producers already wrote.
    var lines: Array[String] = []
    for line in (row.get("warn_lines", []) as Array):
        if String(line) != "" and not lines.has(String(line)):
            lines.append(String(line))
    var kept := float(row.get("keep_kept", SourceForecast.NO_UPKEEP_DEMAND))
    var demand := float(row.get("keep_demand", SourceForecast.NO_UPKEEP_DEMAND))
    var tools_short := bool(row.get("keep_tools_short", false))
    var keeping_hint := HudWorkVocab.site_keeping_hint(row.get("tending", {}) as Dictionary, kept,
        demand, tools_short, String(row.get("keep_tools_named", "")))
    var info_tip := ""
    if HudWorkVocab.site_keeping_is_short(kept, demand):
        if keeping_hint != "" and not lines.has(keeping_hint):
            lines.append(keeping_hint)
    elif tools_short:
        info_tip = keeping_hint
    var need_row := bool(row.get("need_row", false))
    return {
        M_RUNG_MARK: String(row.get("rung_glyph", "")),
        M_RUNG_ART: String(row.get("rung_sprite", "")),
        M_RUNG_TIP: rung_tip,
        M_RING_OFFERED: bool(row.get("ring_offered", false)),
        M_LADDER_KIND: kind, M_LADDER_GLYPH: glyph, M_LADDER_MARK: mark,
        M_LADDER_PROGRESS: progress, M_LADDER_TIP: tip,
        M_LADDER_REPAIR: building_glyph != "" and bool(row.get(ROW_REPAIR_KEY, false)),
        M_LADDER_DECLARED: bool(row.get(ROW_DECLARED_KEY, true)),
        M_FLOOR_GLYPH: floor_glyph, M_FLOOR_TIP: floor_tip,
        M_WARN_LINES: lines, M_INFO_TIP: info_tip,
        M_KEEPERS: keepers, M_BUILDERS: builders, M_KITTED: kitted, M_BARE: bare,
        M_HANDS_TO_BENCH: String(row.get(HudWorkVocab.ROW_HANDS_TO_BENCH_KEY, "")),
        M_HOLD: int(row.get("hold_crew", 0)), M_KIT_NAMES: String(row.get("kit_names", "")),
        M_CREW: workers + builders,
        M_NEED_ROW: need_row, M_NEED_CREW: int(row.get("muster_crew", 0)),
        M_LENT: int(row.get("lent_to_hunt", 0)),
        M_ROW: row,
    }

## `handlers` carries `on_ladder: Callable(anchor: Control)`.
## The ladder slot: the `⌃` offer, or the chip filling to the build's progress. Both open the rung card.
static func _add_ladder(marks: HBoxContainer, model: Dictionary, handlers: Dictionary) -> void:
    var kind := String(model.get(M_LADDER_KIND, LADDER_NONE))
    if kind == LADDER_NONE:
        return
    var glyph := String(model.get(M_LADDER_GLYPH, ""))
    var building := kind != LADDER_OFFER
    var face := HudWorkVocab.WORK_ROW_BUILDING_FORMAT % [glyph,
        HudFormat.progress_percent(float(model.get(M_LADDER_PROGRESS, 0.0)))] \
        if building else HudWorkVocab.WORK_ROW_READY_FORMAT % glyph
    var on_ladder: Callable = handlers.get("on_ladder", Callable())
    # A rung with bundled art wears it in the chip's face beside the percent (or the offer chevron); the
    # text glyph stays the face when the mark id has no texture. `face` (the glyph form) is still what the
    # chip's state meta records, so a harness reads one spelling either way.
    var art := HudSprites.for_mark(String(model.get(M_LADDER_MARK, "")))
    var progress_pct := HudFormat.progress_percent(float(model.get(M_LADDER_PROGRESS, 0.0)))
    var face_text := face
    if art != null:
        face_text = HudWorkVocab.WORK_ROW_BUILDING_SPRITE_FORMAT % progress_pct if building \
            else HudWorkVocab.WORK_ROW_READY_SPRITE_TEXT
    var chip_tip := String(model.get(M_LADDER_TIP, ""))
    var repair := building and bool(model.get(M_LADDER_REPAIR, false))
    if repair:
        # By icon and colour, never a longer label: the mallet, the percent, the WARN fill.
        art = HudSprites.for_mark(HudWorkVocab.WORK_ROW_REPAIR_MARK)
        face_text = HudWorkVocab.WORK_ROW_BUILDING_SPRITE_FORMAT % progress_pct if art != null else face
        chip_tip = HudWorkVocab.WORK_ROW_REPAIR_TIP
        # Staffed like any build: the line under it is what a regular build says, with its crew or with nobody on it.
        chip_tip += SourceForecast.TOOLTIP_LINE_SEPARATOR + String(model.get(M_LADDER_TIP, ""))
    if building and not repair and not bool(model.get(M_LADDER_DECLARED, true)):
        # Part-built and nobody ordered it: the press chooses how to build it, it does not stop anything.
        chip_tip += (SourceForecast.TOOLTIP_LINE_SEPARATOR if chip_tip != "" else "") + HudWorkVocab.WORK_ROW_UNORDERED_TIP
    var chip := build_chip(face_text, float(model.get(M_LADDER_PROGRESS, 0.0)) if building else 0.0,
        chip_tip, building, kind == LADDER_STALLED or repair,
        func(anchor: Control) -> void:
            if on_ladder.is_valid():
                on_ladder.call(anchor), art, repair)
    chip.set_meta(HudWorkVocab.WORK_STRIP_REPAIR_META, repair)
    chip.set_meta(HudWorkVocab.WORK_STRIP_LADDER_META, kind)
    chip.set_meta(HudWorkVocab.WORK_ROW_BUILD_KIND_META, kind)
    chip.set_meta(HudWorkVocab.WORK_ROW_BUILD_STATE_META, face)
    chip.set_meta(HudWorkVocab.WORK_ROW_MODEL_META, model.get(M_ROW, {}))
    marks.add_child(chip)

## **A BUTTON THAT FILLS.** A `PanelContainer` over one rect: the ghost button (chrome and hit area,
## FIRST so it draws beneath), the progress fill, then the face, transparent to the pointer so every
## click lands on the button. `on_press` receives the container as the anchor for the rung card.
static func build_chip(face: String, progress: float, tip: String, filled: bool, warn: bool,
        on_press: Callable, sprite: Texture2D = null, repair: bool = false) -> PanelContainer:
    var chip := PanelContainer.new()
    chip.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
    chip.custom_minimum_size = Vector2(HudWorkVocab.WORK_STRIP_LADDER_MIN_WIDTH, 0.0)
    chip.tooltip_text = tip
    var button := Button.new()
    button.focus_mode = Control.FOCUS_NONE
    button.tooltip_text = tip
    HudStyle.apply_button(button, "ghost")
    HudWidgets.trim_button_padding(button, HudWorkVocab.WORK_STRIP_CHIP_PADDING_V)
    if warn:
        for state in ["normal", "hover", "pressed"]:
            var box := button.get_theme_stylebox(state).duplicate() as StyleBoxFlat
            if box != null:
                box.border_color = HudStyle.WARN
                button.add_theme_stylebox_override(state, box)
    button.pressed.connect(func() -> void: on_press.call(chip))
    chip.add_child(button)
    if filled:
        chip.add_child(fill_layer(progress, HudStyle.WARN if repair else HudStyle.SIGNAL_DEEP))
    # A repair's fill is WARN, so its figure takes the plain ink: WARN on WARN cannot be read.
    chip.add_child(_chip_face(face, warn and not repair, sprite))
    return chip

static func _chip_face(face: String, warn: bool, sprite: Texture2D = null) -> MarginContainer:
    var inner := MarginContainer.new()
    inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
    for side in ["margin_left", "margin_right"]:
        inner.add_theme_constant_override(side, HudWorkVocab.WORK_STRIP_CHIP_PADDING_H)
    var label := Label.new()
    label.text = face
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    label.add_theme_font_size_override("font_size", HudWorkVocab.WORK_ROW_FONT_SIZE)
    label.add_theme_color_override("font_color", HudStyle.WARN if warn else HudStyle.INK)
    if sprite == null:
        inner.add_child(label)
        return inner
    # ART FACE: a TextureRect (the chip is a PanelContainer, not a Button, so `Button.icon` is not on offer)
    # beside the percent label, in one centred row.
    var row := HBoxContainer.new()
    row.alignment = BoxContainer.ALIGNMENT_CENTER
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_theme_constant_override("separation", HudWorkVocab.WORK_STRIP_CHIP_ART_SEPARATION)
    row.add_child(HudWidgets.build_marker_icon(sprite, "", HudWorkVocab.WORK_ROW_ICON_WIDTH,
        HudWorkVocab.WORK_ROW_FONT_SIZE))
    row.add_child(label)
    inner.add_child(row)
    return inner

## **THE PROGRESS FILL**: a full-rect layer whose coloured child spans the left `progress` of it. Stamped
## with the progress it was drawn at so a harness reads the number and not the pixels.
static func fill_layer(progress: float, fill: Color = HudStyle.SIGNAL_DEEP) -> Control:
    var layer := Control.new()
    layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var amount := clampf(progress, 0.0, 1.0)
    var bar := ColorRect.new()
    bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
    bar.color = Color(fill, HudWorkVocab.WORK_STRIP_FILL_ALPHA)
    bar.anchor_left = 0.0
    bar.anchor_top = 0.0
    bar.anchor_bottom = 1.0
    bar.anchor_right = amount
    bar.offset_left = 0.0
    bar.offset_right = 0.0
    bar.offset_top = 0.0
    bar.offset_bottom = 0.0
    layer.add_child(bar)
    layer.set_meta(HudWorkVocab.WORK_STRIP_FILL_META, amount)
    return layer
