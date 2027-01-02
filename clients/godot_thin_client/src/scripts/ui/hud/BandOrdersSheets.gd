class_name BandOrdersSheets

## **WHAT AN ORDER RUNS** (#860): its rows, their names and takes, the leader's portrait and the words a
## job says about one row. All-`static`.

# ---- Pieces ---------------------------------------------------------------------------------------

static func portrait(band: Dictionary, size: float) -> Control:
    var art := LeaderPortrait.make(int(band.get("faction", HudConst.PLAYER_FACTION_ID)), false,
        HudOrdersVocab.is_council(band), String(band.get("leader_name", "")), LeaderPortrait.era_for_band(band))
    if is_equal_approx(size, LeaderPortrait.PORTRAIT_SIZE):
        return art
    # A scaled Control still reserves its unscaled minimum, so the portrait rides inside a holder
    # of the drawn size and is scaled down within it.
    var holder := Control.new()
    holder.custom_minimum_size = Vector2(size, size)
    holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
    art.custom_minimum_size = Vector2.ZERO
    art.scale = Vector2.ONE * (size / LeaderPortrait.PORTRAIT_SIZE)
    holder.add_child(art)
    return holder

## What the leader has to do with one row, in words: `<Leader> hunts this for the food order.` on a chief's
## row, `<Leader> could hunt this for the food order.` on the player's; a working (`extract`) reads as the
## stand sentences.
static func row_sentence(band: Dictionary, kind: String, source_kind: String, chiefs: bool) -> String:
    var verb := String((HudOrdersVocab.ROW_VERBS.get(kind, {}) as Dictionary).get(_verb_key(source_kind), "works"))
    var is_stand := source_kind == HudConst.LABOR_KIND_EXTRACT
    if chiefs:
        return (HudOrdersVocab.STRIP_STAND_FORMAT if is_stand else HudOrdersVocab.STRIP_ROW_FORMAT) \
            % HudOrdersVocab.who_verb(band, verb) + HudOrdersVocab.STRIP_ROW_LINK_FORMAT % kind \
            + HudOrdersVocab.STRIP_ROW_END
    var base_verb := verb.trim_suffix("s")
    if is_stand:
        return HudOrdersVocab.OFFER_STAND_FORMAT % [HudOrdersVocab.who(band), base_verb] + HudOrdersVocab.STRIP_ROW_END
    return HudOrdersVocab.OFFER_ROW_FORMAT % [HudOrdersVocab.who(band), base_verb, kind]

## The `ROW_VERBS` key a source kind reads: hunt, extract, else forage.
static func _verb_key(source_kind: String) -> String:
    if source_kind == SourceForecast.LABOR_KIND_HUNT:
        return "hunt"
    if source_kind == HudConst.LABOR_KIND_EXTRACT:
        return "extract"
    return "forage"

static func no_row_words(band: Dictionary, material: String) -> String:
    var format := HudOrdersVocab.NO_ROW_NOTE_COUNCIL_FORMAT if HudOrdersVocab.is_council(band) \
        else HudOrdersVocab.NO_ROW_NOTE_FORMAT
    return format % [HudOrdersVocab.who(band), material, HudOrdersVocab.PLAYER_VERBS.get(material, "work")]

## The total's tooltip: what the chief's rows bring in of `kind`, then what the player's own do.
## `""` when the player's bring in none.
static func take_split_tip(band: Dictionary, sources: Array, kind: String) -> String:
    var theirs := 0.0
    var yours := 0.0
    for source in sources:
        var amount := HudOrdersVocab.product_of(source["row"], kind)
        if bool(source["yours"]):
            yours += amount
        else:
            theirs += amount
    if yours <= 0.0:
        return ""
    return HudOrdersVocab.TAKE_SPLIT_TOOLTIP_FORMAT % [HudOrdersVocab.possessive(band), theirs, yours]

# ---- Stone and wood -------------------------------------------------------------------------------

## The chief's rows of a material: `labor_assignments` extract rows of `material` he owns.
static func material_rows(band: Dictionary, material: String) -> Array:
    var rows: Array = []
    for row in band.get("labor_assignments", []):
        if row is Dictionary and String((row as Dictionary).get("kind", "")) == HudConst.LABOR_KIND_EXTRACT \
                and String((row as Dictionary).get("material", "")) == material \
                and HudOrdersVocab.row_is_chiefs(row as Dictionary):
            rows.append(row)
    return rows

## The player's own rows that bring `material` in, whatever they work.
static func own_material_rows(band: Dictionary, material: String) -> Array:
    var rows: Array = []
    for row in band.get("labor_assignments", []):
        if row is Dictionary and not HudOrdersVocab.row_is_chiefs(row as Dictionary) \
                and HudOrdersVocab.product_of(row, material) > 0.0:
            rows.append(row)
    return rows

## A material row's name: the stand by its tile, else the hunt or harvest it is.
static func material_source_name(row: Dictionary, material: String, herd_label: Callable) -> String:
    if String(row.get("kind", "")) == HudConst.LABOR_KIND_EXTRACT:
        return HudOrdersVocab.SITE_NAME_FORMAT % [material.capitalize(),
            int(row.get("target_x", -1)), int(row.get("target_y", -1))]
    return source_name(row, herd_label)

# ---- Food and fodder ------------------------------------------------------------------------------

## The chief's forage and hunt rows listed under `kind` (his store rows are not food sites), then every
## other row that brings the kind's product in, so the list adds up to the order's `take`. `yours` marks
## the rows the player crews. Each `{row, yours}`.
static func order_sources(band: Dictionary, kind: String) -> Array:
    var sources: Array = []
    for row_variant in band.get("labor_assignments", []):
        if not (row_variant is Dictionary):
            continue
        var row: Dictionary = row_variant
        var chiefs := HudOrdersVocab.row_is_chiefs(row)
        var listed_site := chiefs and HudOrdersVocab.row_order_kind(row) == kind \
                and String(row.get("kind", "")) in [SourceForecast.LABOR_KIND_FORAGE, SourceForecast.LABOR_KIND_HUNT]
        if listed_site or HudOrdersVocab.product_of(row, kind) > 0.0:
            sources.append({"row": row, "yours": not chiefs})
    return sources

## The herd a wire assignment hunts.
static func herd_of(row: Dictionary) -> String:
    return String(row.get("fauna_id", row.get("herd_id", "")))

static func source_name(row: Dictionary, herd_label: Callable) -> String:
    if String(row.get("kind", "")) == SourceForecast.LABOR_KIND_HUNT:
        return HudWorkVocab.WORK_ROW_HUNT_FORMAT % String(herd_label.call(herd_of(row)))
    return HudOrdersVocab.ROW_HARVEST_FORMAT % [int(row.get("target_x", -1)), int(row.get("target_y", -1))]
