//! Every knowledge the ladder teaches (rung `earns_knowledge` plus `standalone_knowledges`) needs
//! authored copy in two GDScript tables for the knowledge screen's "What it lets you do" and "How
//! it is learned" text. A standalone one has no catalog-derived fallback at all (`ritual`, then
//! `writing`, shipped blank); a rung-taught lesson should carry authored text too.

use std::fs;
use std::path::PathBuf;

const LADDER_JSON: &str = "src/data/intensification_ladder.json";
const UNLOCK_NOTES_FILE: &str =
    "../clients/godot_thin_client/src/scripts/ui/hud/FactionReadouts.gd";
const UNLOCK_NOTES_TABLE: &str = "KNOWLEDGE_UNLOCK_NOTES";
const PRACTISE_NOTES_FILE: &str =
    "../clients/godot_thin_client/src/scripts/ui/hud/hud_knowledge_vocab.gd";
const PRACTISE_NOTES_TABLE: &str = "PRACTISE_NOTES";
/// A standalone knowledge known to be taught, so a parser that finds nothing cannot pass.
const LIVENESS_ID: &str = "ritual";
/// A rung-taught knowledge known to be taught, so the rung half cannot silently collect nothing.
const RUNG_LIVENESS_ID: &str = "conservationism";

fn manifest_path(rel: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(rel)
}

/// Every `earns_knowledge` string anywhere under `value` (the rungs sit under per-branch lists).
fn collect_earned(value: &serde_json::Value, out: &mut Vec<String>) {
    match value {
        serde_json::Value::Object(map) => {
            for (key, v) in map {
                match (key.as_str(), v.as_str()) {
                    ("earns_knowledge", Some(id)) => out.push(id.to_string()),
                    _ => collect_earned(v, out),
                }
            }
        }
        serde_json::Value::Array(items) => items.iter().for_each(|v| collect_earned(v, out)),
        _ => {}
    }
}

/// Every knowledge the ladder teaches: each rung's `earns_knowledge` plus every standalone one,
/// de-duplicated.
fn taught_ids() -> Vec<String> {
    let text = fs::read_to_string(manifest_path(LADDER_JSON)).expect("read ladder json");
    let json: serde_json::Value = serde_json::from_str(&text).expect("parse ladder json");
    let mut ids = Vec::new();
    collect_earned(&json, &mut ids);
    ids.extend(
        json["standalone_knowledges"]
            .as_array()
            .expect("standalone_knowledges array")
            .iter()
            .map(|e| e["knowledge"].as_str().expect("knowledge id").to_string()),
    );
    let mut seen = std::collections::HashSet::new();
    ids.retain(|id| seen.insert(id.clone()));
    ids
}

/// Ids in the table's literal block that carry a non-empty string value. Only lines inside
/// `const <table> ... }` count, and a line must START with the quoted key, so a comment cannot pass.
fn keys_with_copy(source: &str, table: &str) -> Vec<String> {
    let marker = format!("const {table}");
    let mut inside = false;
    let mut keys = Vec::new();
    for line in source.lines() {
        let trimmed = line.trim();
        if !inside {
            inside = trimmed.starts_with(&marker);
            continue;
        }
        if trimmed.starts_with('}') {
            break;
        }
        let Some(rest) = trimmed.strip_prefix('"') else {
            continue;
        };
        let Some((key, after)) = rest.split_once("\":") else {
            continue;
        };
        let value = after.trim().trim_end_matches(',').trim();
        if value.len() > 2 && value.starts_with('"') && value.ends_with('"') {
            keys.push(key.to_string());
        }
    }
    keys
}

fn missing(source: &str, table: &str, ids: &[String]) -> Vec<String> {
    let have = keys_with_copy(source, table);
    ids.iter()
        .filter(|id| !have.contains(id))
        .cloned()
        .collect()
}

fn check_source(source: &str, label: &str, table: &str, ids: &[String]) {
    let have = keys_with_copy(source, table);
    assert!(
        have.iter().any(|k| k == LIVENESS_ID),
        "parser found no `{LIVENESS_ID}` entry in {table} ({label}); the parser or table moved"
    );
    let gone = missing(source, table, ids);
    assert!(
        gone.is_empty(),
        "knowledge(s) {gone:?} the ladder teaches have no copy in {table} ({label}). This table is \
         what the knowledge screen shows for a knowledge the ladder teaches; add a non-empty entry."
    );
}

fn check(file: &str, table: &str, ids: &[String]) {
    let source = fs::read_to_string(manifest_path(file)).expect("read gd file");
    check_source(&source, file, table, ids);
}

#[test]
fn every_taught_knowledge_has_client_copy() {
    let ids = taught_ids();
    assert!(!ids.is_empty(), "no taught knowledges parsed");
    assert!(
        ids.iter().any(|i| i == LIVENESS_ID),
        "`{LIVENESS_ID}` not collected"
    );
    assert!(
        ids.iter().any(|i| i == RUNG_LIVENESS_ID),
        "`{RUNG_LIVENESS_ID}` not collected: the rung half found nothing"
    );
    check(UNLOCK_NOTES_FILE, UNLOCK_NOTES_TABLE, &ids);
    check(PRACTISE_NOTES_FILE, PRACTISE_NOTES_TABLE, &ids);
}

#[test]
fn a_missing_entry_is_reported() {
    let src =
        "const T := {\n\t# \"ghost\": \"in a comment\",\n\t\"a\": \"x\",\n\t\"b\": \"\",\n}\n";
    let ids: Vec<String> = ["a", "b", "ghost"].map(String::from).to_vec();
    assert_eq!(missing(src, "T", &ids), vec!["b", "ghost"]);
}
