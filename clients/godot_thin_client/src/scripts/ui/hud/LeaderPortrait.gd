class_name LeaderPortrait
extends Control

## **THE LEADER'S PORTRAIT SQUARE** (#859) at the head of the Band tab's leader block. Three states:
## `empty` (no leader yet -- a dimmed frame and a faint silhouette), filled (a chief), and filled
## with `council` (an elders' council, whose speaker's portrait wears a small group badge).
##
## **THE ART SEAM**: a named leader draws one of eight faces from their level's set, picked by `portrait_path`
## (FNV-1a of the name, so the same leader keeps the same slot). An empty slot, a blank name or a missing face draws
## `PORTRAIT_TEXTURE_PATH`; with that missing too the head-and-shoulders silhouette is drawn in the band's
## faction map colour (`MapView.faction_color`, the tint FactionMark and the map's banners use).

## Fallback art (empty slot, blank name, missing face); the drawn silhouette is the last resort.
const PORTRAIT_TEXTURE_PATH := "res://assets/portraits/leader_placeholder.png"
## The levels a leader can lead; each has its own face set of `PORTRAIT_COUNT` faces. Band and tribe
## leaders share the early set; a city ward's leaders wear the city set. The nation set is on disk and
## wired here but nothing selects it until nations exist (#858).
const ERA_EARLY := 0
const ERA_CITY := 1
const ERA_NATION := 2
const PORTRAIT_COUNT := 8
const PORTRAIT_PATH_FORMATS := {
    ERA_EARLY: "res://assets/portraits/leader_%02d.png",
    ERA_CITY: "res://assets/portraits/city_leader_%02d.png",
    ERA_NATION: "res://assets/portraits/nation_leader_%02d.png",
}
## FNV-1a 32-bit over the name's UTF-8 bytes (`name_slot`, which the war-leader faces use too).
const FNV_OFFSET_BASIS := 2166136261
const FNV_PRIME := 16777619
const FNV_MASK := 0xFFFFFFFF

## The square's logical side.
const PORTRAIT_SIZE := 48.0
## Frame outline width, and the inset the artwork keeps from it.
const FRAME_WIDTH := 1.0
const FRAME_INSET := 2.0
## Silhouette geometry as fractions of the square: head circle centre/radius, and the shoulders'
## half-ellipse centre-y and radii (its lower half is never drawn, so it reads as a bust).
const HEAD_CENTER := Vector2(0.5, 0.36)
const HEAD_RADIUS := 0.17
const SHOULDER_CENTER_Y := 0.92
const SHOULDER_RADIUS_X := 0.34
const SHOULDER_RADIUS_Y := 0.34
const SHOULDER_POINTS := 24
## Alphas: a leader's silhouette is full strength; an empty slot is a ghost of it.
const FILLED_ALPHA := 1.0
const EMPTY_ALPHA := 0.22
const EMPTY_FRAME_ALPHA := 0.55
## The council badge: a disc in the bottom-right corner holding three dots.
const BADGE_RADIUS := 8.0
const BADGE_MARGIN := 1.0
const BADGE_DOT_RADIUS := 1.4
const BADGE_DOT_SPACING := 4.0
const BADGE_OUTLINE_WIDTH := 1.0
const BADGE_DOT_COUNT := 3
const BADGE_ARC_POINTS := 24

var _faction: int = HudConst.PLAYER_FACTION_ID
var _empty := false
var _council := false
var _leader_name := ""
var _era := ERA_EARLY

## The level a band's leaders lead: the city set when the band is a ward of a city (the test
## `HudFormat.band_leader_phrase` uses for the ward phrases), else the early set.
static func era_for_band(band: Dictionary) -> int:
    if int(band.get(HudTribeVocab.KEY_CITY_ID, HudTribeVocab.NO_CITY)) != HudTribeVocab.NO_CITY:
        return ERA_CITY
    return ERA_EARLY

## The slot `leader_name` takes in a set of `count` faces: FNV-1a 32-bit of its UTF-8 bytes, mod `count`.
## THE ONE name-to-face hash: the civil faces here and the war-leader faces (`InitialsDisc.portrait_index`)
## both read it, so a name keeps one slot in every set. Pure and stable across runs.
static func name_slot(leader_name: String, count: int) -> int:
    var hash_value := FNV_OFFSET_BASIS
    for byte in leader_name.to_utf8_buffer():
        hash_value = ((hash_value ^ int(byte)) * FNV_PRIME) & FNV_MASK
    return hash_value % count

## The face file for `leader_name` in `era`'s set: its `name_slot` plus one (the slot is the same in
## every set; only the set changes). The ONE place the path is computed. A blank name has no face of
## its own and gets "".
static func portrait_path(leader_name: String, era: int = ERA_EARLY) -> String:
    if leader_name.strip_edges() == "":
        return ""
    var format: String = PORTRAIT_PATH_FORMATS.get(era, PORTRAIT_PATH_FORMATS[ERA_EARLY])
    return format % (name_slot(leader_name, PORTRAIT_COUNT) + 1)

## A portrait for `faction`'s leader `leader_name`. `empty` dims it to a vacancy; `council` adds the
## group badge (the face is then the council speaker's, which is `leader_name`).
static func make(faction: int, empty: bool, council: bool, leader_name := "",
        era: int = ERA_EARLY) -> LeaderPortrait:
    var portrait := LeaderPortrait.new()
    portrait._era = era
    portrait._leader_name = leader_name
    portrait._faction = faction
    portrait._empty = empty
    portrait._council = council and not empty
    portrait.custom_minimum_size = Vector2(PORTRAIT_SIZE, PORTRAIT_SIZE)
    portrait.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    portrait.mouse_filter = Control.MOUSE_FILTER_PASS
    return portrait

func is_empty_slot() -> bool:
    return _empty

func is_council() -> bool:
    return _council

## True when any portrait art is on disk: the placeholder or a face from the set.
static func has_art() -> bool:
    if ResourceLoader.exists(PORTRAIT_TEXTURE_PATH):
        return true
    for format in PORTRAIT_PATH_FORMATS.values():
        for index in range(1, PORTRAIT_COUNT + 1):
            if ResourceLoader.exists(String(format) % index):
                return true
    return false

## The art path this square draws, or "" when none exists (the silhouette is drawn).
func _art_path() -> String:
    if not _empty:
        # The chosen era's face, else the early set's face for the same name.
        for era in [_era, ERA_EARLY]:
            var face := portrait_path(_leader_name, era)
            if face != "" and ResourceLoader.exists(face):
                return face
    return PORTRAIT_TEXTURE_PATH if ResourceLoader.exists(PORTRAIT_TEXTURE_PATH) else ""

## The drawn square: the control's own side (a row may shrink it), `PORTRAIT_SIZE` before layout.
func _side() -> float:
    var side := minf(size.x, size.y)
    return side if side > 0.0 else PORTRAIT_SIZE

func _draw() -> void:
    var box := Rect2(Vector2.ZERO, Vector2(_side(), _side()))
    draw_rect(box, HudStyle.GROUND_2, true)
    var alpha := EMPTY_ALPHA if _empty else FILLED_ALPHA
    # Through IconSprites' cache, never a bare `load`: a texture only this local holds is freed when
    # `_draw` returns, before the canvas renders the command, and the square draws solid white.
    var art_path := _art_path()
    var tex := IconSprites.texture_for(art_path, false) if art_path != "" else null
    if tex != null:
        draw_texture_rect(tex, box.grow(-FRAME_INSET), false, Color(1.0, 1.0, 1.0, alpha))
    else:
        _draw_silhouette(alpha)
    var frame := HudStyle.LINE
    frame.a = EMPTY_FRAME_ALPHA if _empty else 1.0
    draw_rect(box, frame, false, FRAME_WIDTH)
    if _council:
        _draw_badge()

func _draw_silhouette(alpha: float) -> void:
    var tint := MapView.faction_color(_faction, MapView.BAND_FACTION_FALLBACK_COLOR)
    tint.a = alpha
    var side := _side()
    draw_circle(HEAD_CENTER * side, HEAD_RADIUS * side, tint)
    var points := PackedVector2Array()
    var centre := Vector2(0.5 * side, SHOULDER_CENTER_Y * side)
    for i in range(SHOULDER_POINTS + 1):
        var angle := PI + PI * float(i) / float(SHOULDER_POINTS)
        points.append(centre + Vector2(cos(angle) * SHOULDER_RADIUS_X, sin(angle) * SHOULDER_RADIUS_Y) * side)
    draw_colored_polygon(points, tint)

func _draw_badge() -> void:
    var inset := BADGE_RADIUS + BADGE_MARGIN
    var centre := Vector2(_side() - inset, _side() - inset)
    draw_circle(centre, BADGE_RADIUS, HudStyle.PANEL_SOLID)
    draw_arc(centre, BADGE_RADIUS, 0.0, TAU, BADGE_ARC_POINTS, HudStyle.INK_DIM, BADGE_OUTLINE_WIDTH)
    var first := -BADGE_DOT_SPACING * float(BADGE_DOT_COUNT - 1) * 0.5
    for i in range(BADGE_DOT_COUNT):
        draw_circle(centre + Vector2(first + BADGE_DOT_SPACING * float(i), 0.0), BADGE_DOT_RADIUS, HudStyle.INK)
