#!/usr/bin/env bash
#
# Take pictures of the live interface: one per kind of selection, at each window size.
#
#   scripts/look_shots.sh [--scenario <file>] [--out <folder>] [--only=<kind>] [--size=<WxH>]
#
# It builds the client extension and the server, starts a server of its own, loads the scenario, and
# has the real client take the pictures (clients/godot_thin_client/tools/look_shots.gd). It stops
# only the server it started. LOOK_SHOTS_PORT_BASE moves it off its default port block.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

SCENARIO="core_sim/scenarios/settlement_city_playtest.json"
OUT="clients/godot_thin_client/ui_preview_out/look_shots"
# Another scene that runs on a loaded world takes the same server (`overlay_thumbs.sh`).
SCENE="${LOOK_SHOTS_SCENE:-res://tools/look_shots.tscn}"
PORT_BASE="${LOOK_SHOTS_PORT_BASE:-46000}"
# Printed by run_stack.sh once the scenario is loaded.
READY_LINE="--server-only: no client is seated"
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --scenario) SCENARIO="$2"; shift ;;
    --out) OUT="$2"; shift ;;
    --only=*|--size=*) ARGS+=("$1") ;;
    *) echo "[look shots] unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
LOGS="$(mktemp -d)"
STACK_PID=""

cleanup() {
  if [[ -n "$STACK_PID" ]]; then
    kill "$STACK_PID" 2>/dev/null || true
    wait "$STACK_PID" 2>/dev/null || true
  fi
  rm -rf "$LOGS"
}
trap cleanup EXIT

echo "[look shots] Building (the first build takes a while)..."
cargo xtask godot-build
cargo build --release -p core_sim --bin server
godot --headless --path clients/godot_thin_client --import >/dev/null

echo "[look shots] Starting the server..."
scripts/run_stack.sh --server-only --no-record --port-base "$PORT_BASE" --scenario "$SCENARIO" \
  > "$LOGS/stack.log" 2>&1 &
STACK_PID=$!
until grep -qF -- "$READY_LINE" "$LOGS/stack.log"; do
  if ! kill -0 "$STACK_PID" 2>/dev/null; then
    tail -n 30 "$LOGS/stack.log" >&2
    echo "[look shots] The server did not start." >&2
    exit 1
  fi
  sleep 0.5
done

echo "[look shots] Taking the pictures..."
status=0
env FALCON_ATTACH_WORLD=1 STREAM_ENABLED=true \
  STREAM_HOST=127.0.0.1 STREAM_PORT=$((PORT_BASE + 2)) \
  COMMAND_HOST=127.0.0.1 COMMAND_PORT=$((PORT_BASE + 1)) COMMAND_PROTO_PORT=$((PORT_BASE + 1)) \
  LOG_HOST=127.0.0.1 LOG_PORT=$((PORT_BASE + 3)) \
  scripts/preview.sh "$SCENE" -- --out="$OUT" ${ARGS[@]+"${ARGS[@]}"} \
  > "$LOGS/client.log" 2>&1 || status=$?

grep -E "^look_shots|SCRIPT ERROR|ERROR:" "$LOGS/client.log" || true
if [[ $status -ne 0 ]]; then
  tail -n 30 "$LOGS/client.log" >&2
  echo "[look shots] Failed." >&2
  exit "$status"
fi
echo "[look shots] Done: $OUT"
