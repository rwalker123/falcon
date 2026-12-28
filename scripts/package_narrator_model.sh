#!/usr/bin/env bash
#
# Put the spoken narrator into a release package: the int8 model, ONLY the voices the game uses, and
# the licence texts their terms require. build_macos.sh and build_windows.sh call it.
#
#   scripts/package_narrator_model.sh <destination directory>
#
# The voices are read from HudNarratorVocab.VOICES, so changing a voice there changes what ships.
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <destination directory>" >&2
  exit 2
fi
mkdir -p "$1"
dest="$(cd "$1" && pwd)"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
vocab="$script_dir/../clients/godot_thin_client/src/scripts/ui/hud/hud_narrator_vocab.gd"
source_dir="${NARRATOR_MODEL_DIR:-$HOME/.cache/falcon/narrator_model}"
model="kokoro-v1.0.int8.onnx"
voices="voices-v1.0.bin"

"$script_dir/fetch_narrator_model.sh"

members=()
while IFS= read -r voice; do
  members+=("$voice.npy")
done < <(sed -n 's/.*KEY_VOICE: "\([a-z_]*\)".*/\1/p' "$vocab" | sort -u)
if [[ ${#members[@]} -eq 0 ]]; then
  echo "no voices found in $vocab" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# The voices file is a zip with one .npy per voice; unzip fails if a named voice is not in it.
unzip -q "$source_dir/$voices" "${members[@]}" -d "$work"
rm -f "$dest/$voices"
# -0: the native reader is built without deflate, so a compressed member would fail to load.
(cd "$work" && zip -q -0 -X "$dest/$voices" "${members[@]}")

cp "$source_dir/$model" "$dest/$model"
cp "$script_dir/narrator_dist/LICENSES.txt" "$dest/LICENSES.txt"
echo "narrator packaged in $dest: ${members[*]}"
