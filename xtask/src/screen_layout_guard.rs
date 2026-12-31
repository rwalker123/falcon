//! `cargo xtask screen-layout-guard` — the gate on the client's screen maths.
//!
//! `tools/screen_layout_guard.tscn` computes `ScreenLayout`'s rectangles at every canvas size the
//! interface plan names, with the band panel on each edge, and checks `UiScaler`'s size rule. It is
//! a Godot scene for the reason `hotkey-guard` is one: the functions under test are GDScript.
//!
//! The native extension is NOT built: nothing here decodes a snapshot.

use std::error::Error;
use std::io::{self, Write};
use std::path::Path;
use std::process::Command;

pub fn run(args: Vec<String>) -> Result<(), Box<dyn Error>> {
    if let Some(unexpected) = args.first() {
        return Err(format!(
            "screen-layout-guard: unknown argument '{unexpected}' (this command takes none)"
        )
        .into());
    }

    let client_dir = Path::new("clients").join("godot_thin_client");
    crate::decode_guard::ensure_project_imported(&client_dir)?;

    let output = Command::new("godot")
        .arg("--headless")
        .arg("--path")
        .arg(&client_dir)
        .arg("res://tools/screen_layout_guard.tscn")
        .output()
        .map_err(|err| {
            format!("screen-layout-guard: failed to launch `godot` ({err}). Is it on PATH?")
        })?;

    io::stdout().write_all(&output.stdout)?;
    io::stderr().write_all(&output.stderr)?;

    if !output.status.success() {
        return Err(format!(
            "screen-layout-guard failed (godot exited with {}) — see the problems above",
            output.status
        )
        .into());
    }
    Ok(())
}
