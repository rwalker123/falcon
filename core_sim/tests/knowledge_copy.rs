//! A knowledge no rung teaches has no catalog-derived note on the client's knowledge screen, so
//! its "What it lets you do" and "How it is learned" copy comes only from two GDScript tables.
//! `ritual` and then `writing` shipped with those blank; this guard fails the build instead.

use std::fs;
use std::path::PathBuf;

const LADDER_JSON: &str = "src/data/intensification_ladder.json";
const UNLOCK_NOTES_FILE: &str =
    "../clients/godot_thin_client/src/scripts/ui/hud/FactionReadouts.gd";
const UNLOCK_NOTES_TABLE: &str = "KNOWLEDGE_UNLOCK_NOTES";
const PRACTISE_NOTES_FILE: &str =
    "../clients/godot_thin_client/src/scripts/ui/hud/hud_knowledge_vocab.gd";
const PRACTISE_NOTES_TABLE: &str = "PRACTISE_NOTES";
/// A standalone knowledge known to be in the roster, so a parser that finds nothing cannot pass.
const LIVENESS_ID: &str = "ritual";

fn manifest_path(rel: &str) -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(rel)
}

fn standalone_ids() -> Vec<String> {
    let text = fs::read_to_string(manifest_path(LADDER_JSON)).expect("read ladder json");
    let json: serde_json::Value = serde_json::from_str(&text).expect("parse ladder json");
    json["standalone_knowledges"]
        .as_array()
        .expect("standalone_knowledges array")
        .iter()
        .map(|e| e["knowledge"].as_str().expect("knowledge id").to_string())
        .collect()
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
        "standalone knowledge(s) {gone:?} have no copy in {table} ({label}). No rung teaches them, \
         so this table is what the knowledge screen shows for them; add a non-empty entry."
    );
}

fn check(file: &str, table: &str, ids: &[String]) {
    let source = fs::read_to_string(manifest_path(file)).expect("read gd file");
    check_source(&source, file, table, ids);
}

#[test]
fn every_standalone_knowledge_has_client_copy() {
    let ids = standalone_ids();
    assert!(!ids.is_empty(), "no standalone_knowledges parsed");
    assert!(
        ids.iter().any(|i| i == LIVENESS_ID),
        "`{LIVENESS_ID}` not standalone"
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
