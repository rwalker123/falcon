//! Build script: stamp a non-stale server build id into the crate.
//!
//! Computes `CORE_SIM_BUILD_ID` at compile time as `<commit-date>-<short-hash>`
//! (e.g. `2026-07-09-a1b2c3d`) by shelling out to `git`, so the value read by
//! `crate::BUILD_ID` always reflects the actual build and can never be a stale
//! hand-bumped constant. Falls back to `dev-unknown` when git is unavailable
//! (offline/CI/exported source) — robustness over precision. Re-runs whenever
//! HEAD or the checked-out ref moves so a new commit re-stamps.

use std::path::{Path, PathBuf};
use std::process::Command;

/// Value stamped when git metadata cannot be resolved. Kept in sync with the
/// `option_env!` fallback in `lib.rs`.
const FALLBACK_BUILD_ID: &str = "dev-unknown";

fn main() {
    // The build script itself is a rerun trigger.
    println!("cargo:rerun-if-changed=build.rs");

    // Re-stamp when a new commit is checked out. `.git` lives at the workspace
    // root, not the crate dir, so locate it from CARGO_MANIFEST_DIR and handle a
    // worktree (`.git` is a file, not a directory) gracefully.
    if let Some(git_dir) = locate_git_dir() {
        register_head_rerun_triggers(&git_dir);
    }

    emit_public_scenarios();

    let build_id = git_build_id().unwrap_or_else(|| FALLBACK_BUILD_ID.to_string());
    println!("cargo:rustc-env=CORE_SIM_BUILD_ID={build_id}");
}

/// `<commit-date>-<short-hash>`, e.g. `2026-07-09-a1b2c3d`, or `None` if either
/// git invocation fails (git absent, not a repo, no commits yet).
fn git_build_id() -> Option<String> {
    let short_hash = git_output(&["rev-parse", "--short", "HEAD"])?;
    let commit_date = git_output(&["show", "-s", "--format=%cs", "HEAD"])?;
    if short_hash.is_empty() || commit_date.is_empty() {
        return None;
    }
    // Append `-dirty` when the working tree has uncommitted changes, so the stamp on a binary built
    // from an edited tree is distinguishable from one built at the clean commit. Without this, a HEAD
    // hash alone reads identical whether or not uncommitted code was compiled in — which hid a live
    // bug (a server built from uncommitted worktree edits stamped the same as the committed HEAD).
    // Mirrors `scripts/run_stack.sh`'s client stamp. `--porcelain` is empty iff the tree is clean.
    let dirty = match git_output(&["status", "--porcelain"]) {
        Some(status) if !status.is_empty() => "-dirty",
        _ => "",
    };
    Some(format!("{commit_date}-{short_hash}{dirty}"))
}

/// Run `git <args>` in the crate dir (inside the repo) and return trimmed stdout,
/// or `None` on any failure.
fn git_output(args: &[&str]) -> Option<String> {
    let output = Command::new("git").args(args).output().ok()?;
    if !output.status.success() {
        return None;
    }
    let text = String::from_utf8(output.stdout).ok()?;
    Some(text.trim().to_string())
}

/// Resolve the `.git` directory (following a worktree `.git` file) by walking up
/// from `CARGO_MANIFEST_DIR`. Returns `None` when no `.git` is found.
fn locate_git_dir() -> Option<PathBuf> {
    let manifest_dir = PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").ok()?);
    for ancestor in manifest_dir.ancestors() {
        let dot_git = ancestor.join(".git");
        if dot_git.is_dir() {
            return Some(dot_git);
        }
        if dot_git.is_file() {
            // Worktree: `.git` is a file containing `gitdir: <path>`.
            return resolve_worktree_git_dir(&dot_git);
        }
    }
    None
}

/// Parse a worktree `.git` file (`gitdir: <path>`) into an absolute `.git` dir.
fn resolve_worktree_git_dir(git_file: &Path) -> Option<PathBuf> {
    let contents = std::fs::read_to_string(git_file).ok()?;
    let raw = contents.strip_prefix("gitdir:")?.trim();
    let path = PathBuf::from(raw);
    let path = if path.is_absolute() {
        path
    } else {
        git_file.parent()?.join(path)
    };
    Some(path)
}

/// Emit `rerun-if-changed` for `HEAD`, the ref it points at and the HEAD reflog, so
/// committing on the current branch re-stamps the build id.
///
/// **Only a path that EXISTS is ever registered.** Cargo treats a missing
/// `rerun-if-changed` path as permanently changed: the build script reruns and the
/// whole crate recompiles on *every* invocation, with no edit anywhere. That is what
/// a worktree got from the naive `<git_dir>/<ref>` — a worktree's `git_dir` is its
/// private `.git/worktrees/<name>`, which holds `HEAD` but **no `refs/`**; branch
/// refs live in the common dir. A packed ref has no loose file in either place. The
/// reflog is the trigger that survives both: it is per-worktree and is appended by
/// every commit, checkout and reset.
fn register_head_rerun_triggers(git_dir: &Path) {
    let head_path = git_dir.join("HEAD");
    register_if_present(&head_path);
    register_if_present(&git_dir.join(HEAD_REFLOG));

    if let Ok(head) = std::fs::read_to_string(&head_path) {
        if let Some(ref_rel) = head.strip_prefix("ref:") {
            register_if_present(&common_git_dir(git_dir).join(ref_rel.trim()));
        }
    }
}

/// The HEAD reflog, relative to a (worktree-private) git dir.
const HEAD_REFLOG: &str = "logs/HEAD";

/// The file a worktree's private git dir names its shared git dir in.
const COMMON_DIR_FILE: &str = "commondir";

fn register_if_present(path: &Path) {
    if path.exists() {
        println!("cargo:rerun-if-changed={}", path.display());
    }
}

/// The git dir that holds the shared refs: a worktree's private dir names it in
/// `commondir` (a path relative to itself, normally `../..`); a plain checkout has no
/// such file and is its own common dir.
fn common_git_dir(git_dir: &Path) -> PathBuf {
    match std::fs::read_to_string(git_dir.join(COMMON_DIR_FILE)) {
        Ok(contents) => git_dir.join(contents.trim()),
        Err(_) => git_dir.to_path_buf(),
    }
}

/// The folder of scenarios that ship in every build, relative to the crate dir.
const PUBLIC_SCENARIO_DIR: &str = "scenarios/public";
/// The extension a scenario file carries.
const SCENARIO_EXTENSION: &str = "json";
/// The generated table's file name under `OUT_DIR`; `core_sim::scenario` `include!`s it.
const PUBLIC_SCENARIOS_FILE: &str = "public_scenarios.rs";

/// Enumerate `scenarios/public/*.json` (sorted) and generate `$OUT_DIR/public_scenarios.rs`: a
/// `&[(&str, &str)]` of `(file name, include_str! of the absolute path)`. Built in, the way configs
/// are, because a shipped server has no repo on disk. Reruns when the folder or any file changes.
fn emit_public_scenarios() {
    let manifest_dir =
        PathBuf::from(std::env::var("CARGO_MANIFEST_DIR").expect("cargo sets CARGO_MANIFEST_DIR"));
    let out_dir = PathBuf::from(std::env::var("OUT_DIR").expect("cargo sets OUT_DIR"));
    let dir = manifest_dir.join(PUBLIC_SCENARIO_DIR);
    println!("cargo:rerun-if-changed={}", dir.display());

    let mut names: Vec<String> = std::fs::read_dir(&dir)
        .map(|entries| {
            entries
                .filter_map(Result::ok)
                .filter_map(|entry| entry.file_name().into_string().ok())
                .filter(|name| {
                    Path::new(name).extension().and_then(|ext| ext.to_str())
                        == Some(SCENARIO_EXTENSION)
                })
                .collect()
        })
        .unwrap_or_default();
    names.sort();

    let mut table = String::from("&[\n");
    for name in &names {
        let path = dir.join(name);
        println!("cargo:rerun-if-changed={}", path.display());
        table.push_str(&format!(
            "    ({name:?}, include_str!({:?})),\n",
            path.display().to_string()
        ));
    }
    table.push_str("]\n");
    std::fs::write(out_dir.join(PUBLIC_SCENARIOS_FILE), table)
        .expect("write the generated public scenario table");
}
