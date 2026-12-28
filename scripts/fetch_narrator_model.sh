#!/usr/bin/env bash
#
# Download the spoken narrator's model files (docs/plan_telling_narrator.md) into the ONE copy every
# checkout on this machine shares: ~/.cache/falcon/narrator_model, or $NARRATOR_MODEL_DIR. The client
# looks there by default, so this runs once per machine, not once per worktree.
#
#   scripts/fetch_narrator_model.sh            # int8 model (88 MB, ~2x faster on CPU) + voices
#   scripts/fetch_narrator_model.sh --fp32     # the 310 MB fp32 model instead (a dev build prefers it when both are present)
#
# Idempotent: a file already present is skipped. A release build runs it itself
# (scripts/package_narrator_model.sh).
set -euo pipefail

DEST="${NARRATOR_MODEL_DIR:-$HOME/.cache/falcon/narrator_model}"
BASE_URL="https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0"
MODEL="kokoro-v1.0.int8.onnx"
VOICES="voices-v1.0.bin"

# The two files a release ships are pinned: a file that is not the one we tested never gets packaged.
expected_sha256() {
  case "$1" in
    kokoro-v1.0.int8.onnx) echo 6e742170d309016e5891a994e1ce1559c702a2ccd0075e67ef7157974f6406cb ;;
    voices-v1.0.bin) echo bca610b8308e8d99f32e6fe4197e7ec01679264efed0cac9140fe9c29f1fbf7d ;;
  esac
}

case "${1:-}" in
  "") ;;
  --fp32) MODEL="kokoro-v1.0.onnx" ;;
  -h|--help)
    sed -n '3,/^set /{/^#/p;}' "${BASH_SOURCE[0]}"
    exit 0
    ;;
  *)
    echo "unknown argument: $1 (try --fp32 or --help)" >&2
    exit 2
    ;;
esac

mkdir -p "$DEST"

verify() {
  local name="$1" path="$2" want got
  want="$(expected_sha256 "$name")"
  [[ -z "$want" ]] && return 0
  got="$(shasum -a 256 "$path" | cut -d' ' -f1)"
  [[ "$got" == "$want" ]] && return 0
  echo "$path is not the expected $name (sha256 $got, want $want); delete it and run this again" >&2
  return 1
}

fetch() {
  local name="$1"
  if [[ -s "$DEST/$name" ]]; then
    verify "$name" "$DEST/$name"
    echo "have $name"
    return
  fi
  echo "fetching $name"
  # Download under a name of this run's own and rename, so an interrupted run never leaves a
  # truncated file the idempotence check would accept, and two worktrees fetching at once cannot
  # write into each other's download.
  local part="$DEST/$name.part.$$"
  curl -fL --retry 3 -o "$part" "$BASE_URL/$name"
  verify "$name" "$part" || { rm -f "$part"; return 1; }
  mv "$part" "$DEST/$name"
}

fetch "$MODEL"
fetch "$VOICES"
echo "narrator model ready in $DEST"
