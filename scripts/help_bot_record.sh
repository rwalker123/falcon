#!/bin/zsh
# Help bot experiment (#1107): record one AI-played scenario game for help-digest reports.
#
#   scripts/help_bot_record.sh <scenario> <profile> <port-base> <turns> <out-dir>
#
# Loads core_sim/scenarios/<scenario>_playtest.json, seats a utility AI with <profile> on faction 0
# for <turns> turns, and writes the server's run record to <out-dir>/<scenario>_<profile> (the
# directory `sim_ai help-digest --record` reads). Needs target/release/{server,sim_ai} and
# target/debug/xtask built. Each concurrent run needs its own <port-base> (four ports from it).
# Then, for example:
#   target/release/sim_ai help-digest --record <out-dir>/<name> --seat 0 \
#       --ticks 2,4,6,8,10,12,14,16,18,20,22,24,26,28,30 --out <digests-dir>/<name>
set -e
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
scenario=$1; profile=$2; base=$3; turns=$4; out=$5
name=${scenario}_$profile
record=$out/$name
logs=$out/play_$name
rm -rf "$record"
mkdir -p "$record" "$logs"
SIM_PORT_BASE=$base SIM_RECORD_DIR=$record "$repo/target/release/server" > "$logs/server.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null' EXIT
sleep 5  # the server's ports open after config load; xtask fails on a closed port
"$repo/target/debug/xtask" command --port $((base + 1)) load_scenario \
    "$repo/core_sim/scenarios/${scenario}_playtest.json" > "$logs/xtask.log" 2>&1
"$repo/target/release/sim_ai" --host 127.0.0.1 --command-port $((base + 1)) \
    --stream-port $((base + 2)) --faction 0 --brain utility --profile "$profile" \
    --difficulty hard --turns "$turns" --log-dir "$logs" > "$logs/ai.log" 2>&1
echo "$name recorded"
