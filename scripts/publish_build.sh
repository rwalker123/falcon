#!/usr/bin/env bash
# Uploads one built release to Cloudflare R2, where invited playtesters download it from
# https://outofthecradlegame.com/playtest. scripts/release_build.sh runs this after building; run it
# by hand only to retry an upload that failed. Setup: docs/desktop_builds.md → "Download storage".
#
# The bucket holds two builds, `daily` and `stable`, at addresses that never change:
#   <channel>/OutOfTheCradle-setup.exe     the Windows installer
#   <channel>/OutOfTheCradle-windows.zip   the same files, to unzip and run
#   <channel>/OutOfTheCradle-macos.dmg
#   <channel>/build.json                   build number, commit, publish time
# Every publish replaces both, so they are the same build for now. `stable` is copied from `daily`
# inside R2, so the two can never be different builds of the same number.
#
# `last_build` is the newest build number taken. It is written BEFORE the games, so a publish that
# fails part way never hands its number to a different build. It only ever goes up: publishing an
# older build again, to go back to it, leaves it alone. build.json is written after the games: while a
# publish runs, or after one failed, a channel's games can differ from what its build.json says.
#
# Usage:  scripts/publish_build.sh <build number> <commit sha> <setup exe> <windows zip> <macos dmg>
#         scripts/publish_build.sh --last-build     print the newest build number taken, or 0 if none
#
# Exit status: 0 on success; 1 when R2 refused or the upload failed; 2 on a usage or setup problem.
set -euo pipefail

remote="${FALCON_DOWNLOADS_REMOTE:-falcon-downloads}"
bucket="${FALCON_DOWNLOADS_BUCKET:-outofthecradle-builds}"
root="$remote:$bucket"

for tool in rclone jq; do
    command -v "$tool" >/dev/null || { echo "Missing $tool: brew install $tool" >&2; exit 2; }
done
# Captured first: `rclone | grep -q` under pipefail can fail on a match, because grep exits early.
remotes="$(rclone listremotes)"
if ! grep -qx "$remote:" <<<"$remotes"; then
    echo "rclone has no '$remote' remote. Setup: docs/desktop_builds.md → \"Download storage\"" >&2
    exit 2
fi

# Prints the newest build number taken, or 0 if none.
read_last_build() {
    local files
    # List first: "no build yet" is an answer, but an unreachable bucket must stop the release.
    if ! files="$(rclone lsf --files-only "$root")"; then
        echo "Could not read the '$bucket' bucket (the error is above)." >&2
        return 1
    fi
    if grep -qx "last_build" <<<"$files"; then
        rclone cat "$root/last_build" | jq -e 'numbers'
    else
        echo 0
    fi
}

if [[ "${1:-}" == "--last-build" ]]; then
    read_last_build
    exit 0
fi

if [[ $# -ne 5 || ! "$1" =~ ^[0-9]+$ || ! -f "$3" || ! -f "$4" || ! -f "$5" ]]; then
    sed -n '/^# Usage:/,/^# *scripts.*--last-build/p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
fi
build="$1"; sha="$2"; setup_exe="$3"; windows_zip="$4"; macos_dmg="$5"

# ⛔ KEEP no-store. The addresses never change, and Cloudflare caches these file types by default: without
# this, players keep getting the old build, and a cached copy can outlive a change to who may log in.
no_store="Cache-Control: private, no-store"

# put <local file> <path in the bucket> [extra rclone args]
put() {
    local file="$1" name="$2"; shift 2
    # --ignore-times: always replace, never skip a file that looks unchanged.
    rclone copyto --ignore-times --header-upload "$no_store" "$@" "$file" "$root/$name"
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
jq -n --argjson build "$build" --arg sha "$sha" --arg published "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{build: $build, sha: $sha, published: $published}' > "$work/build.json"

last_build="$(read_last_build)"
if (( build > last_build )); then
    echo "$build" > "$work/last_build"
    put "$work/last_build" last_build
elif (( build < last_build )); then
    echo "b$build is older than b$last_build; the next release will still be b$(( last_build + 1 ))."
fi

echo "Uploading b$build to daily..."
# The saved file's name carries the build number, so a player can say which build they have.
# put_game <local file> <name without its extension> <extension>
put_game() {
    put "$1" "daily/$2.$3" \
        --header-upload "Content-Disposition: attachment; filename=\"$2-b$build.$3\""
}
put_game "$setup_exe" OutOfTheCradle-setup exe
put_game "$windows_zip" OutOfTheCradle-windows zip
put_game "$macos_dmg" OutOfTheCradle-macos dmg
put "$work/build.json" daily/build.json

echo "Copying daily to stable..."
for name in OutOfTheCradle-setup.exe OutOfTheCradle-windows.zip OutOfTheCradle-macos.dmg build.json; do
    rclone copyto --ignore-times "$root/daily/$name" "$root/stable/$name"
done

for channel in daily stable; do
    live="$(rclone cat "$root/$channel/build.json" | jq -er '.build')"
    if [[ "$live" != "$build" ]]; then
        echo "FAILED — $channel says b$live after publishing b$build." >&2
        exit 1
    fi
done
echo "Published b$build to daily and stable: https://outofthecradlegame.com/playtest"
