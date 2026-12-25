# Suggested Commands
- `cargo make setup` — bootstrap workspace dependencies.
- `cargo run -p core_sim --bin server` — launch the headless simulation server with snapshot/log sockets.
- `godot4 --path clients/godot_thin_client src/Main.tscn` — start the inspector client against the local server.
- `RUST_LOG=info cargo run -p core_sim --bin server` — run the server with structured tracing output.
- `cargo nextest run -p core_sim --lib --bins --test <file>` — run the Rust tests covering a change; `cargo nextest run --workspace --locked` runs them all (`cargo test --doc` for doc tests).
- `cargo bench -p core_sim --bench turn_bench` — run the deterministic turn benchmark suite.
- `cargo xtask prepare-client` — regenerate FlatBuffers bindings and refresh the Godot GDExtension after schema changes.
- `pre-commit run --all-files` — invoke formatting/lint hooks (wraps `cargo fmt` + `cargo clippy`).