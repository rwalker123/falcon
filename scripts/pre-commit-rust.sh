#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-all}"
# `--if-staged` is what the pre-commit hooks pass: do nothing when the commit has no Rust-related
# file. Without it the check always runs, so a run by hand checks the tree whatever is staged.
ONLY_IF_STAGED="${2:-}"

REPO_ROOT="$(git rev-parse --show-toplevel)"
GENERATED_BINDINGS="$REPO_ROOT/shadow_scale_flatbuffers/src/generated/snapshot_generated.rs"

# Every file that can change what rustfmt or clippy reports: Rust sources, manifests and the lock
# file, cargo's own config, and the two schemas a build script turns into Rust.
RUST_RELATED='(\.(rs|toml|fbs|proto)|(^|/)Cargo\.lock)$'

# ⛔ WHY A COMMIT WITH NO RUST IN IT IS WORTH SKIPPING, EVEN WITH A WARM target/. core_sim's build
# script stamps the git HEAD into the crate, so every commit makes core_sim and everything above it
# stale: a docs-only commit re-linted all of it for a tree clippy had already passed.
#
# Read from the index here rather than from a `files:` pattern in .pre-commit-config.yaml, because
# pre-commit leaves DELETED files out of the list it matches, and a commit that only deletes a
# module is one that can break the build. `--no-renames` lists both ends of a rename.
#
# Nothing staged at all means the hook was run by hand (`pre-commit run --all-files`): check.
skip_unless_rust_staged() {
  [[ "$ONLY_IF_STAGED" == "--if-staged" ]] || return 0
  local staged
  staged="$(git -c core.quotePath=false diff --cached --name-only --no-renames)"
  [[ -z "$staged" ]] && return 0
  if ! grep -qE "$RUST_RELATED" <<<"$staged"; then
    echo "No Rust-related files staged; skipping $ACTION"
    exit 0
  fi
}

run_flatbuffers() {
  echo "Regenerating FlatBuffers bindings"
  # build.rs declares rerun-if-changed on the .fbs schema only, so cargo will happily skip the
  # build script when its fingerprint is warm but the generated file is gone — and then fail to
  # compile the module that file provides. Drop this one package's fingerprint first in that case.
  # A fresh worktree has nothing to clean and pays nothing for the check.
  if [[ ! -f "$GENERATED_BINDINGS" ]]; then
    cargo clean -p shadow_scale_flatbuffers
  fi
  cargo build --locked -p shadow_scale_flatbuffers
}

run_godot_extension() {
  echo "Building Godot extension (release)"
  cargo build --release -p shadow_scale_godot
}

# Anything that reads the whole workspace needs the generated bindings on disk first — rustfmt
# walks the module tree before it formats anything, and clippy has to compile. A fresh worktree
# has an empty target/, so the first commit in one — including a markdown-only commit — used to
# die on "failed to resolve mod `snapshot_generated`" before either check ran. CI generates them
# in the same order for the same reason (.github/workflows/rust.yml).
ensure_bindings() {
  if [[ ! -f "$GENERATED_BINDINGS" ]]; then
    echo "Generated FlatBuffers bindings missing (fresh worktree?)"
    run_flatbuffers
  fi
}

run_fmt() {
  ensure_bindings
  echo "Running cargo fmt --all -- --check"
  cargo fmt --all -- --check
}

run_clippy() {
  ensure_bindings
  echo "Running cargo clippy --workspace --all-targets --all-features -- -D warnings"
  cargo clippy --workspace --all-targets --all-features -- -D warnings
}

# rustdoc walks the module tree the same way rustfmt does, so it needs the generated bindings for
# the same reason. The scope arguments live in `cargo xtask doc-guard`, not here — a second copy of
# them is exactly the drift the guard's doc comment argues against.
run_doc() {
  ensure_bindings
  echo "Running cargo xtask doc-guard"
  cargo run --quiet --package xtask -- doc-guard
}

skip_unless_rust_staged

case "$ACTION" in
  flatbuffers)
    run_flatbuffers
    ;;
  godot)
    run_godot_extension
    ;;
  fmt)
    run_fmt
    ;;
  clippy)
    run_clippy
    ;;
  doc)
    run_doc
    ;;
  all)
    run_flatbuffers
    run_godot_extension
    run_fmt
    run_clippy
    run_doc
    ;;
  *)
    echo "Unknown action: $ACTION" >&2
    echo "Usage: $0 [flatbuffers|godot|fmt|clippy|doc|all] [--if-staged]" >&2
    exit 1
    ;;
esac
