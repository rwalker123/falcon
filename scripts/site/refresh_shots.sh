#!/usr/bin/env bash
#
# Retake the website's two game screenshots (site/art/shot-map.webp and shot-knowledge.webp).
# Run it after a change to how the map or the knowledge screen looks, then LOOK at both pictures
# before committing them. Nothing else updates them.
#
#   scripts/site/refresh_shots.sh
#
# It builds the client extension and the server, starts a server of its own, loads the scenario,
# and has the real client take the pictures (clients/godot_thin_client/tools/site_shots.gd).
# SITE_SHOTS_PORT_BASE moves it off its default port block if that one is taken.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

SCENARIO="core_sim/scenarios/settlement_city_playtest.json"
PORT_BASE="${SITE_SHOTS_PORT_BASE:-45000}"
# Printed by run_stack.sh once the scenario is loaded.
READY_LINE="--server-only: no client is seated"
WORK="$(mktemp -d)"
STACK_PID=""

cleanup() {
  if [[ -n "$STACK_PID" ]]; then
    kill "$STACK_PID" 2>/dev/null || true
    wait "$STACK_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

echo "[site shots] Building (the first build takes a while)..."
cargo xtask godot-build
cargo build --release -p core_sim --bin server
godot --headless --path clients/godot_thin_client --import >/dev/null

echo "[site shots] Starting the server..."
scripts/run_stack.sh --server-only --no-record --port-base "$PORT_BASE" --scenario "$SCENARIO" \
  > "$WORK/stack.log" 2>&1 &
STACK_PID=$!
until grep -qF -- "$READY_LINE" "$WORK/stack.log"; do
  if ! kill -0 "$STACK_PID" 2>/dev/null; then
    tail -n 30 "$WORK/stack.log" >&2
    echo "[site shots] The server did not start." >&2
    exit 1
  fi
  sleep 0.5
done

echo "[site shots] Taking the pictures..."
if ! env FALCON_ATTACH_WORLD=1 STREAM_ENABLED=true \
  STREAM_HOST=127.0.0.1 STREAM_PORT=$((PORT_BASE + 2)) \
  COMMAND_HOST=127.0.0.1 COMMAND_PORT=$((PORT_BASE + 1)) COMMAND_PROTO_PORT=$((PORT_BASE + 1)) \
  LOG_HOST=127.0.0.1 LOG_PORT=$((PORT_BASE + 3)) \
  scripts/preview.sh res://tools/site_shots.tscn -- --out="$WORK" > "$WORK/client.log" 2>&1; then
  tail -n 30 "$WORK/client.log" >&2
  echo "[site shots] Failed; site/art is unchanged." >&2
  exit 1
fi

mv "$WORK/shot-map.webp" "$WORK/shot-knowledge.webp" site/art/
grep "^site_shots: .*webp" "$WORK/client.log" | sed "s|$WORK|site/art|"
echo "[site shots] Done. Look at both pictures before committing, and if a size above differs from"
echo "[site shots] the width and height in site/index.html, change it there."
