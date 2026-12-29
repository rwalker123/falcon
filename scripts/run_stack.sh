#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

RUN_SERVER=true
RUN_CLIENT=true
RUN_GODOT=false
PORT_BASE=""
# A scenario file to build the world from (docs/plan_scenarios.md), absolute once resolved. Sent to
# the server as `load_scenario` once it listens; the client is then told a world is already running.
SCENARIO_PATH=""
# The env var the client reads to take the world a scenario built underneath it, rather than
# waiting at the menu for one it asked for.
ATTACH_WORLD_ENV="FALCON_ATTACH_WORLD"

# Default port base; base+0 is RESERVED (it carried the retired bincode
# snapshot socket, #388), +1=command, +2=flat/stream, +3=log.
# base=41000 reproduces the historical fixed ports (41000..41003).
DEFAULT_PORT_BASE=41000
# Auto-derived bases are spaced this far apart so each worktree gets its own
# contiguous block of four slots without overlapping its neighbours.
PORT_BLOCK_STRIDE=10
# Number of distinct auto-derived slots (DEFAULT_PORT_BASE .. +99*stride).
PORT_SLOT_COUNT=100

# The server is built RELEASE by default. A debug core_sim is ~15x slower per turn, which the
# player feels directly: click-to-updated-map measured at ~1.9s debug vs ~0.1s release on an
# 80x52 map. That penalty is almost entirely INVISIBLE in the turn profile -- the sim's own
# `turn.completed` is only 161ms of it -- so it reads as "the game is just slow" rather than as a
# build-flag choice, which is exactly how it went unnoticed while #386 optimised the other 6%.
# `--debug` restores the unoptimised build for the two things it actually buys: integer-overflow
# traps (release wraps SILENTLY, and this sim runs on fixed-point Scalar math) and
# debug_assertions. See also the [profile.dev] block in the workspace Cargo.toml, which keeps
# that path usable by optimising dependencies even in a debug build.
SERVER_PROFILE_FLAG="--release"

# The server records the session for `sim_ai viewer` unless --no-record. The run directory
# mirrors the packaged launcher's (`launcher/src/main.rs`: `<runs>/run-<start secs>-<pid>`, the
# server's record under `record/`, the newest KEPT_RUNS kept) so `sim_ai viewer <run dir>` finds
# `record/` where it already looks, and a run played here opens exactly like a packaged one.
# Under the checkout root, because that is the server's cwd here (saves and exports land there
# too); `/runs/` is gitignored.
RECORD=true
RUNS_DIR="$ROOT_DIR/runs"
RUN_ID_PREFIX="run-"
RECORD_SUBDIR="record"
# Same count as the launcher's KEPT_RUNS: a run holds every frame of every seat.
KEPT_RUNS=5
# The human's seat: HudConst.PLAYER_FACTION_ID ("const PLAYER_FACTION_ID := 0" in
# clients/godot_thin_client/src/scripts/ui/hud/hud_const.gd) and the launcher's HUMAN_FACTION_ID.
HUMAN_SEAT=0
RUN_DIR=""
# The run directory the server half chose, for the client half to print the recipe from: Ray
# runs `--server-only` in one terminal and `--client-only` in another, and the recipe has to
# appear where the player is when the GAME ends -- the client's terminal, which never saw the
# server start. One line, the absolute run dir; removed under --no-record so a stale pointer
# from an earlier run is never printed for a session that recorded nothing.
CURRENT_RUN_FILE="$RUNS_DIR/current-run"

# The client is launched only once the server is LISTENING. The menu asks the server a question
# the moment it appears, and an unanswered ask is a latched "Unable to connect to the server"
# notice -- correct for a packaged game, whose launcher hands the client a ready server
# (`launcher/src/main.rs`: `wait_for_ready`), and wrong here for exactly as long as `cargo run`
# used to spend compiling in the background while the client booted in front of it. Same two
# numbers as the launcher's READY_POLL_INTERVAL / READY_TIMEOUT. The timeout covers STARTUP only:
# the build runs in the foreground before it, so a slow compile can never eat it.
READY_POLL_SECONDS=0.25
READY_TIMEOUT_SECONDS=30
# How long a --scenario run waits for the Godot client to build and claim the human seat before the
# rivals start (a cold Godot import plus a client build can take minutes).
CLIENT_SEAT_TIMEOUT_SECONDS=300
# The AI processes started for a scenario's `rivals` section, and how long each gets to prove it
# did not refuse its arguments (an unknown profile exits at once) before the stack carries on.
RIVAL_PIDS=()
# Rivals started by the seat watcher (a subshell) append their pids here, so `cleanup` can stop them.
RIVAL_PIDS_FILE="${TMPDIR:-/tmp}/run_stack_rivals_$$.pids"
RIVAL_STARTUP_GRACE_SECONDS=2
# The server's own exit status for "could not bind the block" (`port_alloc`, under an explicit base).
PORT_ALLOC_EXIT_CODE=2

usage() {
  cat <<'EOF'
Usage: scripts/run_stack.sh [--server-only|--client-only|--godot-only] [--port-base N] [--scenario PATH] [--debug] [--no-record] [--help]
  --server-only  Start only the core simulation server.
  --client-only  Launch only the thin client (expects a running server).
  --godot-only   Launch a bare Godot editor wired to the sim ports.
  --port-base N  Base port for this run. The server binds N..N+3; the client
                 connects to the matching ports. Overrides auto-derivation.
  --scenario PATH
                 DEV: once the server listens, build the world from the scenario
                 file PATH (e.g. core_sim/scenarios/breeding_ceiling_150.json) with
                 `cargo xtask command load_scenario`, then launch the client into
                 that world. A refused file prints every refusal and stops the
                 stack with a non-zero status. Needs the server half.
                 The file's `rivals` entries (faction, profile, difficulty) are
                 played: one `sim_ai --brain utility --profile P --difficulty D`
                 per entry, logging under runs/run-*/seat_<faction>, stopped with
                 the stack. An unknown profile stops the stack. With a client the
                 rivals start only once it has claimed the human seat (a vacant
                 seat auto-submits, so earlier the world would race ahead during
                 the client's boot); with --server-only they start at once and the
                 world runs ahead until a client claims seat 0.
  --debug        Build the server WITHOUT optimisation. Measured cost: a turn
                 goes from ~10ms to ~161ms, and click-to-updated-map from
                 ~0.1s to ~1.9s. Worth it only for the overflow traps and
                 debug_assertions a debug build adds -- never for normal play.
  --no-record    Do not record the session. By default the server writes every
                 frame and command under runs/run-<secs>-<pid>/record (the newest
                 5 runs are kept), runs/current-run points at that run, and when
                 the game ends -- the client exits, or --server-only is stopped --
                 the `sim_ai viewer` lines that open the human's seat are printed.
  -h, --help     Show this help text.

Without any options both the server and the client are started. Rivals are NOT
played here unless --scenario names them in its `rivals` section: the packaged
launcher (scripts/build_macos.sh / build_windows.sh) is what starts one AI
process per rival seat in a normal game.

Port selection (so multiple worktrees/checkouts don't collide):
  1. --port-base N, if given.
  2. Else the SIM_PORT_BASE environment variable, if set.
  3. Else a base derived from this checkout's path. When starting the server,
     the derived block is probed and bumped until four free ports are found.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --server-only)
      RUN_CLIENT=false
      ;;
    --client-only)
      RUN_SERVER=false
      ;;
    --godot-only)
      RUN_SERVER=false
      RUN_CLIENT=false
      RUN_GODOT=true
      ;;
    --port-base)
      shift
      if [[ $# -eq 0 ]]; then
        echo "[run_stack] --port-base requires a value" >&2
        exit 1
      fi
      PORT_BASE="$1"
      ;;
    --port-base=*)
      PORT_BASE="${1#*=}"
      ;;
    --scenario)
      shift
      if [[ $# -eq 0 ]]; then
        echo "[run_stack] --scenario requires a path" >&2
        exit 1
      fi
      SCENARIO_PATH="$1"
      ;;
    --scenario=*)
      SCENARIO_PATH="${1#*=}"
      ;;
    --debug)
      SERVER_PROFILE_FLAG=""
      ;;
    --no-record)
      RECORD=false
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[run_stack] Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
  shift
done

if [[ "$RUN_SERVER" == false && "$RUN_CLIENT" == false && "$RUN_GODOT" != true ]]; then
  echo "[run_stack] Nothing to do: both server and client disabled." >&2
  usage >&2
  exit 1
fi

if [[ -n "$SCENARIO_PATH" ]]; then
  if [[ "$RUN_SERVER" != true ]]; then
    echo "[run_stack] --scenario needs the server half (it is sent to the server this script starts)." >&2
    exit 1
  fi
  if [[ ! -f "$SCENARIO_PATH" ]]; then
    echo "[run_stack] Scenario file not found: $SCENARIO_PATH" >&2
    exit 1
  fi
  # Absolute, because the server reads it from ITS working directory.
  SCENARIO_PATH="$(cd "$(dirname "$SCENARIO_PATH")" && pwd)/$(basename "$SCENARIO_PATH")"
fi

# --- Port base resolution -----------------------------------------------------

# True if something is already listening on 127.0.0.1:$1.
port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null && { exec 3>&- 3<&-; return 0; }
  return 1
}

# True if every BOUND port in the block starting at $1 is free. Slot 0 is
# reserved and nothing binds it, so a stranger sitting on it must not push us to
# another block.
block_free() {
  local base="$1" offset
  for offset in 1 2 3; do
    if port_in_use "$((base + offset))"; then
      return 1
    fi
  done
  return 0
}

port_base_explicit=false
if [[ -n "$PORT_BASE" ]]; then
  port_base_explicit=true
elif [[ -n "${SIM_PORT_BASE:-}" ]]; then
  PORT_BASE="$SIM_PORT_BASE"
  port_base_explicit=true
else
  # Deterministic per-checkout derivation: identical for repeated runs from the
  # same path (so a plain --client-only run reconnects to the block the server
  # used), but distinct across worktrees. Caveat: if the server had to bump off a
  # port collision below, this un-bumped base no longer matches — pass an explicit
  # --port-base / SIM_PORT_BASE to a later --client-only run so both agree.
  path_hash="$(printf '%s' "$ROOT_DIR" | cksum | cut -d' ' -f1)"
  PORT_BASE="$((DEFAULT_PORT_BASE + (path_hash % PORT_SLOT_COUNT) * PORT_BLOCK_STRIDE))"
fi

if ! [[ "$PORT_BASE" =~ ^[0-9]+$ ]]; then
  echo "[run_stack] Invalid port base: '$PORT_BASE' (must be a number)" >&2
  exit 1
fi
if (( PORT_BASE < 1 || PORT_BASE + 3 > 65535 )); then
  echo "[run_stack] Port base $PORT_BASE out of range (need base+3 <= 65535)" >&2
  exit 1
fi

# When we're about to start the server on an auto-derived block, make sure the
# bound ports are actually free; otherwise bump to the next slot (wrapping).
if [[ "$RUN_SERVER" == true && "$port_base_explicit" == false ]]; then
  attempts=0
  while ! block_free "$PORT_BASE"; do
    slot="$(( ( (PORT_BASE - DEFAULT_PORT_BASE) / PORT_BLOCK_STRIDE + 1 ) % PORT_SLOT_COUNT ))"
    PORT_BASE="$((DEFAULT_PORT_BASE + slot * PORT_BLOCK_STRIDE))"
    attempts="$((attempts + 1))"
    if (( attempts >= PORT_SLOT_COUNT )); then
      echo "[run_stack] No free port block found after ${attempts} tries; using $PORT_BASE anyway." >&2
      break
    fi
  done
fi

COMMAND_PORT="$((PORT_BASE + 1))"
STREAM_PORT="$((PORT_BASE + 2))"
LOG_PORT="$((PORT_BASE + 3))"

# The server reads SIM_PORT_BASE; the client reads the individual ports.
export SIM_PORT_BASE="$PORT_BASE"

echo "[run_stack] Port base $PORT_BASE (command=$COMMAND_PORT stream=$STREAM_PORT log=$LOG_PORT; base+0 reserved)"

# --- Build --------------------------------------------------------------------

# Regenerate Godot's global class-name cache when stale. `class_name`-typed
# references (e.g. Hud.gd's `var _band_city_panel: BandCityPanel`) only resolve
# if the class is registered in .godot/global_script_class_cache.cfg, which is
# rewritten by the *editor's* project scan — never by launching the client. So
# after pulling a branch that adds a new `class_name`, a plain client run fails
# with "Could not find type ...". The cache is gitignored (a per-checkout
# artifact), so nothing else keeps it current. Rebuild it if it's missing or if
# any script is newer than it (analogous to build_terrain_textures.sh).
ensure_godot_class_cache() {
  local client_dir="$ROOT_DIR/clients/godot_thin_client"
  local cache="$client_dir/.godot/global_script_class_cache.cfg"

  if [[ -f "$cache" ]] \
      && ! find "$client_dir" -name '*.gd' -newer "$cache" -print -quit \
             2>/dev/null | grep -q .; then
    return 0
  fi

  echo "[run_stack] Regenerating Godot class cache (stale or missing)..."
  if ! godot --headless --editor --quit --path "$client_dir" >/dev/null 2>&1; then
    echo "[run_stack] Warning: class-cache regeneration exited non-zero; continuing." >&2
  fi
}

# Godot never loads a bundled PNG/font/sound directly: it loads the converted copy under
# .godot/imported/, and only an import pass refreshes it -- launching the client does not. So
# after ART changes (a regenerated texture, a new icon) a plain client run keeps drawing the OLD
# asset under a current build stamp. ensure_godot_class_cache above only re-scans when a *.gd
# changed, so an art-only change slipped past it. Re-import when any importable asset is newer
# than this function's own stamp (a stamp of its own, because an import does not necessarily
# touch the class cache, and keying on that would re-import on every launch).
GODOT_IMPORTABLE_EXTENSIONS=(png jpg jpeg webp svg ttf otf woff2 wav ogg mp3 glb gltf)
ensure_godot_import() {
  local client_dir="$ROOT_DIR/clients/godot_thin_client"
  local stamp="$client_dir/.godot/run_stack_import.stamp"
  local name_args=() ext
  for ext in "${GODOT_IMPORTABLE_EXTENSIONS[@]}"; do
    [[ ${#name_args[@]} -gt 0 ]] && name_args+=(-o)
    name_args+=(-iname "*.$ext")
  done

  if [[ -f "$stamp" ]] \
      && ! find "$client_dir" -path "$client_dir/.godot" -prune -o \
             \( "${name_args[@]}" \) -newer "$stamp" -print -quit \
             2>/dev/null | grep -q .; then
    return 0
  fi

  echo "[run_stack] Re-importing Godot assets (art changed since last import)..."
  # Godot 4.7's headless import can crash on SHUTDOWN after it has written everything, so a
  # non-zero exit is a warning, not a failure -- the same stance as the class-cache scan above.
  if ! godot --headless --path "$client_dir" --import >/dev/null 2>&1; then
    echo "[run_stack] Warning: asset import exited non-zero; continuing." >&2
  fi
  mkdir -p "$(dirname "$stamp")"
  touch "$stamp"
}

# A Telling line or a name that changed needs a pronunciation before the narrator can say it, and the
# client embeds them, so this runs BEFORE the client is built. It rewrites the checked-in lexicon
# only when something is missing or left over; commit that change with the text that caused it. Only
# with a server run: the check compiles the sim, which that run builds anyway. Never fatal — an
# unpronounceable line is shown and not spoken (.claude/rules/client/narrator.md).
if [[ "$RUN_SERVER" == true ]]; then
  echo "[run_stack] Checking the narrator's pronunciations..."
  if ! cargo run $SERVER_PROFILE_FLAG -p narrator_lexicon_gen -- --if-needed; then
    echo "[run_stack] Warning: pronunciations not updated; new or changed Telling lines will not be spoken." >&2
  fi
fi

if [[ "$RUN_CLIENT" == true || "$RUN_GODOT" == true ]]; then
  echo "[run_stack] Building Godot package..."
  cargo xtask godot-build
  # Build terrain textures if out of date
  "$ROOT_DIR/scripts/build_terrain_textures.sh"
  # Refresh the global class-name cache if scripts changed since it was built.
  ensure_godot_class_cache
  # Re-import art that changed since the last import (textures load via the import cache).
  ensure_godot_import
  # Stamp the client build id (mirrors core_sim/build.rs' CORE_SIM_BUILD_ID): the
  # git <commit-date>-<short-hash>, plus -dirty when the tree has uncommitted edits.
  # ClientBuild.gd reads this into the build overlay, so the shown cli build can never
  # go stale. On any git failure, remove the stamp so the client falls back to its const.
  stamp_file="$ROOT_DIR/clients/godot_thin_client/build_stamp.txt"
  if build_date=$(git -C "$ROOT_DIR" show -s --format=%cs HEAD 2>/dev/null) \
     && build_hash=$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null) \
     && [[ -n "$build_date" && -n "$build_hash" ]]; then
    build_stamp="${build_date}-${build_hash}"
    [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null)" ]] && build_stamp="${build_stamp}-dirty"
    printf '%s\n' "$build_stamp" > "$stamp_file"
    echo "[run_stack] Client build stamp: $build_stamp"
  else
    rm -f "$stamp_file"
    echo "[run_stack] Client build stamp: git unavailable, using const fallback"
  fi
fi

# --- The run directory ---------------------------------------------------------

# Create this session's run directory and drop every `run-*` directory under RUNS_DIR but the
# newest KEPT_RUNS, by name -- a run id sorts by its start time. Only run directories are touched.
create_run_dir() {
  RUN_DIR="$RUNS_DIR/${RUN_ID_PREFIX}$(date +%s)-$$"
  mkdir -p "$RUN_DIR"
  # Portable (no GNU `head -n -N`, no arrays under bash 3.2's `set -u`): count, then drop the
  # oldest `excess` names. The new directory is already counted, like the launcher's prune.
  local total excess
  total="$(list_runs | wc -l | tr -d ' ')"
  excess=$(( total - KEPT_RUNS ))
  if (( excess > 0 )); then
    list_runs | sort | head -n "$excess" | while IFS= read -r old; do
      [[ -n "$old" ]] && rm -rf "$RUNS_DIR/$old"
    done
  fi
}

# The run directory names under RUNS_DIR, one per line.
list_runs() {
  find "$RUNS_DIR" -mindepth 1 -maxdepth 1 -type d -name "${RUN_ID_PREFIX}*" -exec basename {} \;
}

# What a player runs next, printed on the way out (the launcher prints the same recipe): the
# human's seat is not a sim_ai process, so it has no log directory of its own and is imported
# from the server's record first. `viewer` also imports a recorded seat on the fly, so the second
# line alone works; the first is the explicit form.
print_run_recipe() {
  local run_dir="$1"
  echo
  if [[ -n "$run_dir" ]]; then
    echo "[run_stack] This run was recorded under $run_dir"
    echo "[run_stack] Open the human seat (faction $HUMAN_SEAT) in the viewer with:"
    echo "  cargo run -p sim_ai --release -- import-record $run_dir/$RECORD_SUBDIR --seat $HUMAN_SEAT --out $run_dir/seat_$HUMAN_SEAT"
    echo "  cargo run -p sim_ai --release -- viewer $run_dir --seat $HUMAN_SEAT --out $run_dir/seat_$HUMAN_SEAT.html"
  else
    echo "[run_stack] This run was not recorded (--no-record)."
  fi
  echo "[run_stack] Rivals are played here only when --scenario names them in its rivals section; to play against the AI in a normal game, build and run the packaged launcher (scripts/build_macos.sh or scripts/build_windows.sh)."
}

# The client half's exit: the game has ended, so print the recipe for the run the server half
# pointed at. This process did not start the server, so the pointer file is the only thing that
# says which run -- or that there is none.
report_client_exit() {
  local run_dir=""
  if [[ -f "$CURRENT_RUN_FILE" ]]; then
    IFS= read -r run_dir < "$CURRENT_RUN_FILE" || true
  fi
  if [[ -n "$run_dir" ]]; then
    print_run_recipe "$run_dir"
  else
    echo
    echo "[run_stack] No recorded run to open: the server was started with --no-record, or from another checkout ($CURRENT_RUN_FILE is missing), so the viewer commands cannot be given."
  fi
}

# Runs once. A Ctrl-C fires the INT trap and then, when the script exits, the EXIT trap -- the
# server would be shut down twice (harmless) and the recipe printed twice (noise).
CLEANED_UP=false
cleanup() {
  if [[ "$CLEANED_UP" == true ]]; then
    return 0
  fi
  CLEANED_UP=true
  local rival_pid
  if [[ -n "${SEAT_WATCHER_PID:-}" ]]; then kill "$SEAT_WATCHER_PID" 2>/dev/null || true; fi
  if [[ -f "$RIVAL_PIDS_FILE" ]]; then
    while read -r rival_pid; do RIVAL_PIDS+=("$rival_pid"); done < "$RIVAL_PIDS_FILE"
    rm -f "$RIVAL_PIDS_FILE"
  fi
  for rival_pid in ${RIVAL_PIDS[@]+"${RIVAL_PIDS[@]}"}; do
    if kill -0 "$rival_pid" 2>/dev/null; then
      kill "$rival_pid" 2>/dev/null || true
      wait "$rival_pid" 2>/dev/null || true
    fi
  done
  if [[ -n "${SERVER_PID:-}" ]]; then
    echo
    echo "[run_stack] Shutting down server (pid=$SERVER_PID)..."
    if kill -0 "$SERVER_PID" 2>/dev/null; then
      kill "$SERVER_PID" 2>/dev/null || true
      wait "$SERVER_PID" 2>/dev/null || true
    fi
  fi
  if [[ "$RUN_SERVER" == true ]]; then
    print_run_recipe "$RUN_DIR"
  fi
}

# The scenario file's `rivals` entries, one `faction profile difficulty` line each (none for a file
# without rivals). `start_server` builds `sim_ai` when there are any; `start_rivals` starts them.
scenario_rival_entries() {
  python3 -I -c 'import json,sys
for r in json.load(open(sys.argv[1])).get("rivals", []):
    print(r["faction"], r["profile"], r["difficulty"])' "$SCENARIO_PATH"
}

# The server's environment: ports, and the record directory unless --no-record.
start_server() {
  # Built in the FOREGROUND first, so `cargo run` below has nothing left to compile: a compile
  # error stops the script here, under `set -e`, instead of scrolling past behind a client that
  # then reports a server it cannot reach, and the readiness wait never has to outlast a build.
  echo "[run_stack] Building core simulation server..."
  cargo build $SERVER_PROFILE_FLAG -p core_sim --bin server
  # The scenario's rivals are built here too, before anything starts, for the same reason: they
  # start the moment the client claims its seat, and a build then would leave their seats vacant
  # (auto-submitted) for every turn the player ends while it compiles.
  if [[ -n "$SCENARIO_PATH" && -n "$(scenario_rival_entries)" ]]; then
    echo "[run_stack] Building sim_ai for the scenario's rivals..."
    cargo build $SERVER_PROFILE_FLAG -p sim_ai --bin sim_ai
  fi
  # The readiness wait asks "is something listening on this block", so the block has to be EMPTY
  # before the server starts or a stranger's listener answers for it. An auto-derived base was
  # already bumped to a free block above; an explicit one is honoured exactly, and the server
  # would refuse it with this same status a moment later.
  if ! block_free "$PORT_BASE"; then
    echo "[run_stack] Ports $COMMAND_PORT-$LOG_PORT are not all free -- something (most likely another server) is already listening on port base $PORT_BASE. Stop it, or pass a different --port-base." >&2
    exit "$PORT_ALLOC_EXIT_CODE"
  fi
  # An `env` assignment rather than an export, so a later --client-only run in the same shell is
  # never handed a stale record directory. The expansion is guarded so --no-record passes `env`
  # no empty word (bash 3.2 under `set -u` rejects an empty array here, hence a string).
  local record_env=""
  if [[ "$RECORD" == true ]]; then
    create_run_dir
    printf '%s\n' "$RUN_DIR" > "$CURRENT_RUN_FILE"
    record_env="SIM_RECORD_DIR=$RUN_DIR/$RECORD_SUBDIR"
    echo "[run_stack] Recording this run under $RUN_DIR/$RECORD_SUBDIR"
  else
    rm -f "$CURRENT_RUN_FILE"
  fi
  echo "[run_stack] Starting core simulation server..."
  # The server's output is teed to SERVER_LOG so `wait_for_human_seat` can read its `seat.claimed`
  # line; the terminal still gets every line.
  SERVER_LOG="${TMPDIR:-/tmp}/run_stack_server_$$.log"
  : > "$SERVER_LOG"
  env RUST_LOG=info SIM_PORT_BASE="$PORT_BASE" ${record_env:+"$record_env"} cargo run $SERVER_PROFILE_FLAG -p core_sim --bin server > >(tee "$SERVER_LOG") 2>&1 &
  SERVER_PID=$!
  trap cleanup EXIT INT TERM
}

# Block until the server started above is listening, so the client never boots ahead of it.
# The server binds its whole block at once, before its main loop (`port_alloc::allocate`), so one
# port answering means all three do. The LOG port is the one probed: a connect-and-close there is
# a log client that came and went (one "Dropping log client" line in the server's output), where
# the command port would mint a connection identity for it. A server that has already died will
# never listen, so that is reported at once rather than after the whole timeout. Exits on either
# failure; the EXIT trap `start_server` set stops the server and prints the recipe.
wait_for_server() {
  local polls_left
  # Whole polls, in integer arithmetic: bash has no floats, and READY_POLL_SECONDS is a fraction.
  polls_left="$(awk -v t="$READY_TIMEOUT_SECONDS" -v p="$READY_POLL_SECONDS" 'BEGIN { printf "%d", t / p }')"
  echo "[run_stack] Waiting for the server to listen on port $LOG_PORT..."
  while ! port_in_use "$LOG_PORT"; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
      local server_exit=0
      wait "$SERVER_PID" || server_exit=$?
      echo "[run_stack] The server exited (code=$server_exit) before it was ready; its output is above. Not launching the client." >&2
      # Never 0: a server that returned cleanly without ever listening still failed this run.
      (( server_exit == 0 )) && server_exit=1
      exit "$server_exit"
    fi
    if (( polls_left <= 0 )); then
      echo "[run_stack] The server was not listening on port $LOG_PORT after ${READY_TIMEOUT_SECONDS}s. Not launching the client." >&2
      exit 1
    fi
    polls_left="$((polls_left - 1))"
    sleep "$READY_POLL_SECONDS"
  done
  echo "[run_stack] Server is ready."
}

# Send the scenario to the listening server and stop the stack if it is refused. The xtask prints
# `ok`, or every refusal on its own line, and exits non-zero on a refusal or no answer; `exit 1`
# here fires the EXIT trap `start_server` set, which stops the server.
load_scenario() {
  echo "[run_stack] Loading scenario $SCENARIO_PATH..."
  if ! cargo xtask command --port "$COMMAND_PORT" load_scenario "$SCENARIO_PATH"; then
    echo "[run_stack] The scenario was not loaded (refusals above). Stopping the stack." >&2
    exit 1
  fi
}

# Block until the Godot client has claimed the human seat. A vacant seat is auto-submitted
# (`factions.md` -> "A vacant seat never holds the turn"), so rivals started before the client is
# seated would be the only occupied seat and every turn would resolve at once, racing the world
# ahead through the client's build and boot. The signal is the server's `seat.claimed` line for
# `faction=$HUMAN_SEAT` (`answer_seat_claim`), read from the teed server output with ANSI colour
# stripped. Fails loudly, with the log path, on a dead server or a timeout.
wait_for_human_seat() {
  local polls_left
  polls_left="$(awk -v t="$CLIENT_SEAT_TIMEOUT_SECONDS" -v p="$READY_POLL_SECONDS" 'BEGIN { printf "%d", t / p }')"
  echo "[run_stack] Holding the rivals until the client claims the human seat (faction $HUMAN_SEAT)..."
  until sed $'s/\x1b\\[[0-9;]*m//g' "$SERVER_LOG" | grep "seat\.claimed" | grep -Eq "faction=$HUMAN_SEAT( |$)"; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
      echo "[run_stack] The server exited before the client claimed seat $HUMAN_SEAT; server output: $SERVER_LOG" >&2
      return 1
    fi
    if (( polls_left <= 0 )); then
      echo "[run_stack] The client did not claim seat $HUMAN_SEAT within ${CLIENT_SEAT_TIMEOUT_SECONDS}s; rivals not started. Server output: $SERVER_LOG" >&2
      return 1
    fi
    polls_left="$((polls_left - 1))"
    sleep "$READY_POLL_SECONDS"
  done
  echo "[run_stack] Human seat claimed; starting the rivals."
}

# Start one `sim_ai` per entry of the scenario file's `rivals` section, as the launcher starts one
# per rival seat (`--brain utility`, a `--log-dir` per seat) plus the entry's profile and
# difficulty. The sim ignores the section; this is its only reader. A `sim_ai` that refuses its
# arguments (an unknown profile) exits at once, which is reported and stops the stack.
start_rivals() {
  local entries
  entries="$(scenario_rival_entries)"
  [[ -z "$entries" ]] && return 0
  local rivals_dir="${RUN_DIR:-$RUNS_DIR/${RUN_ID_PREFIX}$(date +%s)-$$}"
  local faction profile difficulty pid
  while read -r faction profile difficulty; do
    mkdir -p "$rivals_dir/seat_$faction"
    echo "[run_stack] Starting rival: faction $faction, profile $profile, difficulty $difficulty (log $rivals_dir/seat_$faction)"
    RUST_LOG=info cargo run $SERVER_PROFILE_FLAG -q -p sim_ai --bin sim_ai -- \
      --host 127.0.0.1 --command-port "$COMMAND_PORT" --stream-port "$STREAM_PORT" \
      --faction "$faction" --brain utility --profile "$profile" --difficulty "$difficulty" \
      --log-dir "$rivals_dir/seat_$faction" > "$rivals_dir/seat_$faction/sim_ai.log" 2>&1 &
    pid=$!
    RIVAL_PIDS+=("$pid")
    echo "$pid" >> "$RIVAL_PIDS_FILE"
    sleep "$RIVAL_STARTUP_GRACE_SECONDS"
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "[run_stack] The rival for faction $faction (profile $profile) exited at once; its log:" >&2
      cat "$rivals_dir/seat_$faction/sim_ai.log" >&2
      exit 1
    fi
  done <<< "$entries"
}

if [[ "$RUN_SERVER" == true && "$RUN_CLIENT" == false && "$RUN_GODOT" != true ]]; then
  # Backgrounded rather than exec'd so the exit path above runs: the recipe is printed
  # whether the server is stopped by Ctrl-C or exits on its own.
  start_server
  if [[ -n "$SCENARIO_PATH" ]]; then
    wait_for_server
    load_scenario
    echo "[run_stack] --server-only: no client is seated, so the rivals start now and the world runs ahead until a client claims seat $HUMAN_SEAT."
    start_rivals
  fi
  set +e
  wait "$SERVER_PID"
  SERVER_EXIT_CODE=$?
  set -e
  exit "$SERVER_EXIT_CODE"
fi

if [[ "$RUN_SERVER" == true && "$RUN_CLIENT" == true ]]; then
  start_server
  wait_for_server
  if [[ -n "$SCENARIO_PATH" ]]; then
    load_scenario
    # The client takes the world the scenario built, not one it asked for.
    export "$ATTACH_WORLD_ENV=1"
    # The rivals wait for the client's seat claim (see `wait_for_human_seat`). The client runs in
    # the foreground below, so a background watcher starts them; a failure there stops the stack
    # by signalling this shell (the TERM trap runs `cleanup`).
    MAIN_PID=$$
    (
      if wait_for_human_seat && start_rivals; then exit 0; fi
      kill -TERM "$MAIN_PID"
    ) &
    SEAT_WATCHER_PID=$!
  fi
fi

CLIENT_EXIT_CODE=0

if [[ "$RUN_CLIENT" == true || "$RUN_GODOT" == true ]]; then
  echo "[run_stack] Launching thin client..."
  # `scripts/preview.sh` drops an override.cfg so a RENDER HARNESS gets a windowed, no-focus
  # window; it removes it again on exit, including on Ctrl-C. A SIGKILL or a crash can still
  # strand one, and a stranded override boots the GAME windowed and UNFOCUSABLE -- an app you
  # cannot click into, with nothing on screen saying why. This is the self-heal: the game's own
  # launcher clears any override it recognises as the harness's.
  #
  # It CANNOT tell a stranded override from one a harness is using right now, and it deletes
  # either -- an unfocusable game is worse than a loud preview. A harness already running has
  # read the file at boot and is unaffected; only one that starts after this point renders with
  # the focus-grabbing window. The message says what happened rather than claiming the file was
  # stale, because it does not know that.
  preview_override="$ROOT_DIR/clients/godot_thin_client/override.cfg"
  if [[ -e "$preview_override" ]] && grep -q 'written by scripts/preview.sh' "$preview_override"; then
    rm -f "$preview_override"
    echo "[run_stack] Removed a scripts/preview.sh override.cfg so the client boots fullscreen"
  fi
  set +e
  if [[ "$RUN_GODOT" == true ]]; then
    env \
      STREAM_ENABLED=true \
      STREAM_HOST=127.0.0.1 \
      STREAM_PORT="$STREAM_PORT" \
      COMMAND_HOST=127.0.0.1 \
      COMMAND_PORT="$COMMAND_PORT" \
      COMMAND_PROTO_PORT="$COMMAND_PORT" \
      LOG_HOST=127.0.0.1 \
      LOG_PORT="$LOG_PORT" \
      INSPECTOR_FONT_SIZE=32 \
      godot
  else
    env \
      STREAM_ENABLED=true \
      STREAM_HOST=127.0.0.1 \
      STREAM_PORT="$STREAM_PORT" \
      COMMAND_HOST=127.0.0.1 \
      COMMAND_PORT="$COMMAND_PORT" \
      COMMAND_PROTO_PORT="$COMMAND_PORT" \
      LOG_HOST=127.0.0.1 \
      LOG_PORT="$LOG_PORT" \
      INSPECTOR_FONT_SIZE=32 \
      godot --path clients/godot_thin_client
  fi
  CLIENT_EXIT_CODE=$?
  set -e
fi

if [[ "$RUN_SERVER" == true && "$RUN_CLIENT" == true ]]; then
  echo "[run_stack] Thin client exited (code=${CLIENT_EXIT_CODE}). Stopping server..."
  trap - EXIT INT TERM
  cleanup
elif [[ "$RUN_CLIENT" == true ]]; then
  echo "[run_stack] Thin client exited (code=${CLIENT_EXIT_CODE})."
  report_client_exit
fi

exit "$CLIENT_EXIT_CODE"
