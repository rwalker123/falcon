#!/usr/bin/env bash
# Decides whether a PR's changes need the Rust CI jobs (.github/workflows/rust.yml). Reads the
# changed paths, one per line, on stdin, and prints `true` or `false`. Run from the repo root.
#
# A PR needs Rust CI unless EVERY changed path is one no Rust code can see:
#   - markdown anywhere (no Rust code reads a `.md` file; docs.yml covers the hub sync);
#   - the website: `site/`, `scripts/site/` and its deploy workflow (site.yml). The same three paths
#     are in rust.yml's push `paths-ignore`, which keeps a website-only merge from building too;
#   - a Godot client file (clients/godot_thin_client/) that is not the Rust native extension, not
#     client config or a golden/test fixture, and that no `.rs` file names.
#
# The last rule is why this is a script and not a `paths-ignore` list. Several Rust tests read
# client files on purpose — `core_sim/tests/food_orders.rs` checks `SourceForecast.gd` against the
# sim, `tuning_manifest_drift.rs` reads `src/config/tuning_manifest.json` — and a fixed ignore list
# would go stale the next time a test starts reading another one. Grepping the Rust sources for the
# path at the time of the PR keeps the rule current by itself.
#
# Usage:  <list of changed paths> | scripts/rust_ci_needed.sh
set -euo pipefail

client_root="clients/godot_thin_client/"
# Client folders Rust builds or reads as a whole, rather than by naming one file: the native
# extension is a workspace crate, `src/config/` holds manifests the sim checks, and `tests/` holds
# the golden snapshot fixtures the decode tests write and compare.
rust_read_client_dirs=("${client_root}native/" "${client_root}src/config/" "${client_root}tests/")

needed=false
saw_any=false
while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    saw_any=true
    [[ "$path" == *.md ]] && continue
    case "$path" in
        site/* | scripts/site/* | .github/workflows/site.yml) continue ;;
    esac
    if [[ "$path" != "$client_root"* ]]; then
        echo "rust_ci_needed: $path is outside the client" >&2
        needed=true
        break
    fi
    for dir in "${rust_read_client_dirs[@]}"; do
        if [[ "$path" == "$dir"* ]]; then
            echo "rust_ci_needed: $path is in $dir, which Rust reads" >&2
            needed=true
            break 2
        fi
    done
    # Rust names client files relative to the repo or to a crate (`../clients/...`), so match on
    # the part from `godot_thin_client/` on, which both spellings contain.
    named="godot_thin_client/${path#"$client_root"}"
    if grep -rqF --include='*.rs' --exclude-dir=target --exclude-dir=.git -- "$named" . 2>/dev/null; then
        echo "rust_ci_needed: $path is named by Rust code" >&2
        needed=true
        break
    fi
done

# No changed paths at all means the list could not be read: run Rust CI rather than skip it.
if [[ "$saw_any" == false ]]; then
    echo "rust_ci_needed: no changed paths given; running Rust CI" >&2
    needed=true
fi
echo "$needed"
