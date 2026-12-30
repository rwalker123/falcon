#!/usr/bin/env bash
# Builds the Windows + macOS playtest packages ON THIS MAC and publishes them to Cloudflare R2,
# where invited playtesters download them (scripts/publish_build.sh). This is the only way a release
# is made: GitHub neither builds nor hosts them (docs/desktop_builds.md → "Releases").
#
# It builds what is on GitHub, never your working tree: the branch is checked out, detached at
# origin/<branch>, in a build checkout of its own (a git worktree at $FALCON_RELEASE_DIR, default
# ~/Library/Caches/falcon-release). That checkout keeps its target/ and Godot import cache between
# builds, so after the first one only what changed is rebuilt.
#
# Every publish REPLACES the `daily` and `stable` downloads, so building a branch replaces the main
# build for everyone who downloads it. The build number is one past the newest one taken,
# including by a publish that failed.
#
# Usage:  scripts/release_build.sh [--ref <branch>] [--no-publish]
#   --ref <branch>   the branch to build (default: main). It must be pushed, and a local copy
#                    with commits GitHub lacks is refused.
#   --no-publish     build both packages and stop: the files stay in the build checkout's dist/
#                    and the published downloads are left as they are.
#
# After publishing, it starts the full Rust checks (.github/workflows/rust.yml) on the branch:
# merges to main do not run them, so a release is when they run. The release does not wait for them.
#
# Needs: gh (logged in), and the one-time setup in docs/desktop_builds.md → "Building locally"
# (rustup target x86_64-pc-windows-msvc, cargo-xwin, Homebrew llvm, flatc, Godot 4.7 + export
# templates) and "Download storage" (rclone and its key). Each missing piece is named before
# anything is built.
#
# Exit status: 0 when both packages built and the downloads are up; 1 when a build or the publish
# failed; 2 on a usage or setup problem before anything was built.
set -euo pipefail

ref="main"
publish=1
# The lowest number a build may take: b377 and earlier were published before the storage kept count.
first_build=378
build_dir="${FALCON_RELEASE_DIR:-$HOME/Library/Caches/falcon-release}"
windows_target="x86_64-pc-windows-msvc"

usage() { sed -n '/^# Usage:/,/^# anything is built/p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ref)
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "--ref needs a branch name" >&2; usage >&2; exit 2
            fi
            ref="$2"; shift 2 ;;
        --no-publish) publish=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

cd "$(git rev-parse --show-toplevel)"
repo_root="$PWD"

# --- preflight: name every missing piece before spending any time ---------------------------
missing=()
[[ "$(uname -s)" == "Darwin" ]] || missing+=("a Mac: the macOS package only builds natively")
gh auth status >/dev/null 2>&1 || missing+=("gh login: gh auth login")
command -v flatc >/dev/null || missing+=("flatc: brew install flatbuffers")
cargo xwin --version >/dev/null 2>&1 || missing+=("cargo-xwin: cargo install cargo-xwin")
rustup target list --installed 2>/dev/null | grep -qx "$windows_target" \
    || missing+=("the Windows Rust target: rustup target add $windows_target")
# The Windows cross-compile needs clang-cl from Homebrew's llvm keg for the C dependencies;
# build_windows.sh puts the keg on PATH itself. It links with Rust's bundled lld, so the separate
# `lld` formula is not needed.
[[ -x /opt/homebrew/opt/llvm/bin/clang-cl || -x /usr/local/opt/llvm/bin/clang-cl ]] \
    || missing+=("LLVM (clang-cl, for the Windows build): brew install llvm")
godot_bin="${GODOT_BIN:-godot}"
if ! command -v "$godot_bin" >/dev/null; then
    missing+=("Godot: set GODOT_BIN=/path/to/godot")
else
    # The export templates must match the editor exactly; Godot names their folder after the first
    # four fields of its version string ("4.7.2.stable.official.<hash>" -> "4.7.2.stable"). Both
    # packages need theirs: macos.zip for the Mac export, the release .exe for the Windows one.
    godot_version="$("$godot_bin" --version 2>/dev/null | head -n1 | cut -d. -f1-4)"
    templates_dir="$HOME/Library/Application Support/Godot/export_templates/$godot_version"
    for template in macos.zip windows_release_x86_64.exe; do
        [[ -f "$templates_dir/$template" ]] \
            || missing+=("Godot $godot_version export template $template (Editor > Manage Export Templates)")
    done
fi
command -v zip >/dev/null || missing+=("zip")
command -v makensis >/dev/null || missing+=("makensis, for the Windows installer: brew install makensis")
if [[ ${#missing[@]} -gt 0 ]]; then
    echo "Cannot build a release yet. Missing:" >&2
    printf '  - %s\n' "${missing[@]}" >&2
    echo "Setup: docs/desktop_builds.md → \"Building locally\"" >&2
    exit 2
fi

# --- the branch, as it is on GitHub -----------------------------------------------------------
# ls-remote exits 2 for "no such branch"; any other failure is network or auth, reported as-is.
ls_status=0
git ls-remote --exit-code --heads origin "refs/heads/$ref" >/dev/null || ls_status=$?
if [[ "$ls_status" -eq 2 ]]; then
    echo "Branch '$ref' is not on GitHub. Push it first: git push -u origin $ref" >&2
    exit 2
elif [[ "$ls_status" -ne 0 ]]; then
    echo "Could not reach GitHub to check branch '$ref' (git ls-remote exit $ls_status)." >&2
    exit 2
fi
# The leading '+' lets a force-pushed branch replace a stale origin/<ref>.
if ! git fetch --quiet origin "+refs/heads/$ref:refs/remotes/origin/$ref"; then
    echo "Could not fetch branch '$ref' from GitHub." >&2
    exit 2
fi
if git rev-parse --verify --quiet "refs/heads/$ref" >/dev/null; then
    unpushed="$(git rev-list --count "origin/$ref..refs/heads/$ref")"
    if [[ "$unpushed" -gt 0 ]]; then
        echo "Branch '$ref' has $unpushed local commit(s) not on GitHub; the build would not include them." >&2
        echo "Push first: git push origin $ref" >&2
        exit 2
    fi
fi
sha="$(git rev-parse "origin/$ref")"
short_sha="$(git rev-parse --short "origin/$ref")"

# --- build number: one past the newest number taken -------------------------------------------
# Read before building, so a missing key or an unreachable bucket stops here and not after the build.
if last_build="$("$repo_root/scripts/publish_build.sh" --last-build)"; then
    build_number=$(( last_build + 1 ))
    (( build_number >= first_build )) || build_number="$first_build"
elif [[ "$publish" -eq 0 ]]; then
    echo "warning: no download storage to number from; calling this build b$first_build" >&2
    build_number="$first_build"
else
    echo "Cannot publish, so nothing was built. (--no-publish builds without the storage.)" >&2
    exit 2
fi

# --- the build checkout -----------------------------------------------------------------------
# One build at a time: two would share the checkout's target/ and dist/.
lock_dir="$build_dir.lock"
if ! mkdir "$lock_dir" 2>/dev/null; then
    echo "A release build is already running (lock: $lock_dir)." >&2
    echo "If none is, remove that directory and retry." >&2
    exit 2
fi
trap 'rmdir "$lock_dir" 2>/dev/null || true' EXIT

if [[ ! -e "$build_dir/.git" ]]; then
    echo "Creating the build checkout at $build_dir (the first build compiles everything)..."
    git worktree prune
    git worktree add --detach "$build_dir" "$sha" >/dev/null
else
    git -C "$build_dir" checkout --quiet --detach --force "$sha"
fi
# Remove tracked-file edits and untracked files, but keep ignored ones (target/, the Godot
# import cache, dist/): they are what makes the next build incremental.
git -C "$build_dir" reset --quiet --hard "$sha"
git -C "$build_dir" clean --quiet -fd

echo "Building b$build_number of '$ref' ($short_sha) in $build_dir..."
begin=$SECONDS
# ⛔ macOS FIRST. Both exports run the macOS Godot editor, and the editor loads the game's
# GDExtension for the platform it runs on. build_macos.sh is what builds and stages that macOS
# library (`cargo xtask godot-build`); build_windows.sh only stages the Windows DLL. Run Windows
# first on a fresh checkout and the editor exports with its extension missing: every script that
# uses a native class fails to load, and the export crashed outright on the first local run
# (signal 11). The CI workflow ran in the other order and logged the same missing library.
if ! BUILD_NUMBER="$build_number" "$build_dir/scripts/build_macos.sh"; then
    echo "FAILED — the macOS package did not build. Nothing was published." >&2
    exit 1
fi
if ! BUILD_NUMBER="$build_number" "$build_dir/scripts/build_windows.sh"; then
    echo "FAILED — the Windows package did not build. Nothing was published." >&2
    exit 1
fi
downloads=(
    "$build_dir/dist/windows/OutOfTheCradle-setup-b$build_number.exe"
    "$build_dir/dist/windows/OutOfTheCradle-windows-b$build_number.zip"
    "$build_dir/dist/macos/OutOfTheCradle-macos-b$build_number.dmg"
)
for download in "${downloads[@]}"; do
    if [[ ! -f "$download" ]]; then
        echo "FAILED — the build finished but $download is missing. Nothing was published." >&2
        exit 1
    fi
done
minutes=$(( (SECONDS - begin) / 60 ))

if [[ "$publish" -eq 0 ]]; then
    echo
    echo "BUILT — b$build_number of '$ref' ($short_sha) in ${minutes} min; not published (--no-publish):"
    printf '  %s\n' "${downloads[@]}"
    exit 0
fi

# --- publish ----------------------------------------------------------------------------------
cd "$repo_root"
publish_command=(scripts/publish_build.sh "$build_number" "$sha" "${downloads[@]}")
if ! "${publish_command[@]}"; then
    echo "FAILED — both packages built, but publishing them failed. Retry without rebuilding:" >&2
    printf '  %s\n' "${publish_command[*]}" >&2
    exit 1
fi

echo
echo "PASSED — build b$build_number of '$ref' ($short_sha) in ${minutes} min."

# --- the full Rust checks, on GitHub's runners ------------------------------------------------
# The downloads are already up, so failing to start them is a warning, not a failed release.
if gh workflow run rust.yml --ref "$ref" >/dev/null; then
    echo "Started the full Rust checks on '$ref': gh run list --workflow rust.yml"
else
    echo "warning: could not start the Rust checks; run: gh workflow run rust.yml --ref $ref" >&2
fi
