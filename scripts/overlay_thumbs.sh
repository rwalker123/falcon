#!/usr/bin/env bash
#
# Make the map view's small overlay pictures from the game itself: each overlay painted on one shipped
# map, cropped to 244x120, into clients/godot_thin_client/assets/map_view/. Commit what changes.
#
#   scripts/overlay_thumbs.sh [--scenario <file>]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

OUT="clients/godot_thin_client/assets/map_view"
LOOK_SHOTS_SCENE="res://tools/overlay_thumbs.tscn" scripts/look_shots.sh --out "$OUT" "$@"
# The run's own preference files are not art.
rm -f "$OUT"/*.cfg
godot --headless --path clients/godot_thin_client --import >/dev/null
