# Desktop Playtest Builds (Windows + macOS)

Playtest packages for Windows and macOS are produced two ways:

- **A release** — `scripts/release_build.sh` builds both on this Mac and uploads them to
  Cloudflare R2, where invited playtesters download them from the website (see *Releases*
  below).
- **Locally, by hand**, with `scripts/build_windows.sh` / `scripts/build_macos.sh` — the
  same scripts a release runs, so a developer build and a release build are identical.

## What a package is

The game is **client/server**: the Godot thin client connects to the `core_sim`
server over local TCP (the client's default ports — snapshot `41002`, command
`41001`, log `41003` — line up with the server's default binds, so no configuration
is needed). Each package therefore ships **both** programs plus a launcher.

```
OutOfTheCradle-windows/              OutOfTheCradle-macos/
  Out of the Cradle.exe  <- dbl-click  Out of the Cradle.app  <- dbl-click
  OutOfTheCradleClient.exe               Contents/MacOS/outofthecradle_launcher
  shadow_scale_godot.dll                 Contents/Helpers/server
  OutOfTheCradleClient.pck               Contents/Helpers/sim_ai
  server.exe                             Contents/Helpers/OutOfTheCradleClient.app
  sim_ai.exe                               Contents/Resources/narrator_model/
  narrator_model/                      README.txt
  README.txt
```

`sim_ai` is the AI player program (crate `sim_ai`): the launcher starts one per rival seat the
server's roster names, beside the server (`.claude/rules/core_sim/launcher.md`).

The server binary is self-contained: every `*_config.json` is `include_str!`-baked
into it, so no data files ship alongside it and the default binds are correct.

`narrator_model/` is the narrator's voice, about 90 MB of each package: the int8 model, the voices
the game uses and their licence texts. `scripts/package_narrator_model.sh` fills it, downloading the
model on the first build (`.claude/rules/client/narrator.md`).

### The installers

- **Windows** (`scripts/windows_dist/installer.nsi`, built with NSIS): installs for the current user
  in `%LOCALAPPDATA%\Programs\Out of the Cradle`, so it needs no administrator password. It adds
  Start menu and desktop shortcuts and an entry in Settings ▸ Apps. Installing over an old version
  replaces it whole. If the game is running, the installer and uninstaller ask the player to close
  it, and Cancel leaves the installed game as it was. ⛔ The folder is fixed on purpose: updating
  and uninstalling delete it, so it must never hold anything else.
- **macOS**: a `.dmg` with the app beside an Applications shortcut. The window's layout is the
  committed `scripts/macos_dist/dmg_layout.DS_Store`, written by `make_dmg_layout.py`.

### The launcher

Both packages are started by one cross-platform Rust binary, the `launcher` crate
(`launcher/src/main.rs`). It replaced the previous `run.bat` / `run.command` pair —
two scripts that had to be maintained in parallel and could not express the two
things that actually matter here:

- **Readiness is observed, not guessed.** Both scripts slept a fixed two seconds
  and hoped. The launcher instead hands *both* children an explicit
  `SIM_PORTS_FILE` and waits for the server to publish it (see
  `core_sim/src/port_alloc.rs` and `clients/godot_thin_client/src/scripts/ServerPortsFile.gd`,
  which both honour that variable verbatim). Owning the path also removes any
  chance of reading a stale handshake left by an earlier crashed run, and it means
  the client follows the server automatically when the default port block is busy
  and the server bumps.
- **No child can be orphaned on Windows.** `run.bat`'s `taskkill` only ran on
  the clean exit path, so a client crash left `server.exe` alive holding the ports.
  The launcher puts every process it starts — the server and one process per
  locally-hosted seat — in a **Job Object** with
  `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`, so Windows reaps them even if the launcher
  itself is killed.

The supervision model itself (one process per seat, why the host's human is not a
special case, and how the reaping guarantee is held for N children) is
`.claude/rules/core_sim/launcher.md`.

It also sets the server's working directory to the per-user data directory, because
`export_map` writes `exports/…json` relative to CWD and a process launched from
inside a `.app` bundle inherits `/`.

On macOS the launcher is the bundle executable and the Godot client `.app` nests in
`Contents/Helpers/` — the standard pattern for a bundle shipping a helper app. The
launcher execs the inner binary directly rather than via `open`, so it keeps the
child PID. It never touches the window server, so the only Dock tile is the
client's.

## Releases

**`scripts/release_build.sh` builds a release on your Mac and publishes it.** It is the only
way a release is made: GitHub neither builds nor hosts them. That keeps the downloads to invited
players, and lets the repo go private without cutting them off: a private repo's Releases page
opens only for people with access to the repo.

- **It builds what is on GitHub, not your working tree.** `--ref <branch>` picks the branch
  (default `main`); a branch that is not pushed, or has local commits GitHub lacks, is
  refused. The branch is checked out, detached at `origin/<branch>`, in a build checkout of
  its own — a git worktree at `~/Library/Caches/falcon-release` (`FALCON_RELEASE_DIR`
  overrides it).
- **Only the first build is slow.** The build checkout keeps its `target/` and Godot import
  cache between builds, so later ones rebuild only what changed.
- **`--no-publish` builds without releasing.** The files stay in the build checkout's
  `dist/` and the published downloads are untouched — for checking a build before playtesters
  get it.
- **It checks the setup first.** Every missing piece of *Building locally* below is named
  before anything compiles. Only one build runs at a time.
- **Publishing replaces the downloads.** `scripts/publish_build.sh` uploads the build as
  `daily`, then copies it to `stable`, so for now the two are always the same build. Building a
  branch replaces the main build for everyone who downloads it. If only the upload fails, the
  script prints the command that retries it without rebuilding.
- **The build number is one past the newest one taken**, read from `last_build` in the bucket. A
  publish that fails keeps its number, and publishing an older build again never lowers it, so no
  two builds share one. The number is in the name the player's browser saves
  (`OutOfTheCradle-setup-b<N>.exe`).
- **Publishing starts the full Rust checks** (`.github/workflows/rust.yml`) on the branch it
  built. Merges to `main` do not run them; otherwise `main` is tested as a whole only on the 1st
  and 15th of each month, and after a dependency or toolchain change.
  The release does not wait for the result: look for it on the Actions tab.

Neither build is signed by a paid developer account — Windows SmartScreen and macOS
Gatekeeper will warn once; the download page and each package's `README.txt` tell the tester how
to proceed (macOS needs a one-time approval in System Settings ▸ Privacy & Security).

## Download storage

Players download from the buttons at the top of **https://outofthecradlegame.com** (the stable
build) or from its `/playtest` page (`site/playtest.html`: both builds and first-launch help). The
pages are public; the files they link to are not. They are in the R2 bucket `outofthecradle-builds`, served
at `downloads.outofthecradlegame.com` behind a Cloudflare Access login that emails a code to
invited addresses only.

| Address | What it is |
|---|---|
| `daily/` | the newest build |
| `stable/` | the build to recommend; the same as `daily` for now |
| `…/OutOfTheCradle-setup.exe` | the Windows installer |
| `…/OutOfTheCradle-windows.zip` | the same Windows files, to unzip and run |
| `…/OutOfTheCradle-macos.dmg` | the Mac game, to drag to Applications |
| `{daily,stable}/build.json` | build number, commit and publish time |
| `last_build` | the newest build number taken |

- **Inviting a player** is adding their email to the Access application's policy in the Cloudflare
  dashboard (Zero Trust ▸ Access controls ▸ Applications). The list lives only there: never put a
  player's email in this repo. The free plan allows 50 people.
- **An uninvited person** sees the same login page, and is told a code was sent, but gets none.

⛔ **The login goes on before the address.** Connecting a custom domain makes a bucket public, and
so does its `r2.dev` address. To set it up again, in this order:

1. R2 ▸ create the bucket `outofthecradle-builds`. Leave its Public Development URL disabled.
2. Zero Trust ▸ Integrations ▸ Identity providers ▸ add **One-time PIN**.
3. Zero Trust ▸ Access controls ▸ Applications ▸ add a self-hosted application for the public
   hostname `downloads.outofthecradlegame.com`, no path, with an **Allow** policy that includes
   **Emails**.
4. Only then: the bucket ▸ Settings ▸ Custom Domains ▸ add `downloads.outofthecradlegame.com`.
5. R2 ▸ API tokens ▸ create one with **Object Read & Write** on this bucket only, and save it on the
   release Mac as the rclone remote `falcon-downloads`: type `s3`, provider `Cloudflare`,
   `no_check_bucket = true`, `endpoint` = the S3 endpoint shown with the token
   (`https://<account id>.r2.cloudflarestorage.com`), and the token's access key ID and secret.

Check it from a private browser window: the download address must show the login page.

## Building locally

### Windows (cross-compiled from macOS/Linux)

One-time setup:

```bash
rustup target add x86_64-pc-windows-msvc   # run inside the repo: it adds to the pinned toolchain
cargo install cargo-xwin        # downloads the Windows CRT/SDK on first build
brew install llvm               # provides lld (the MSVC-ABI linker)
brew install makensis           # builds the installer
# + Godot 4.7 Windows export templates (see "Export templates" below)
```

```bash
scripts/build_windows.sh        # -> dist/windows/OutOfTheCradle-setup.exe and -windows.zip
```

Everything targets the **MSVC ABI** (`x86_64-pc-windows-msvc`), matching Godot's
official Windows builds — the most compatible target for the GDExtension.

### macOS (native, on a Mac)

Needs the Rust version pinned in `rust-toolchain.toml` (the first `cargo` command
in the repo installs it), `flatc` on `PATH`, and Godot 4.7 with the macOS export
templates. Then:

```bash
scripts/build_macos.sh          # -> dist/macos/OutOfTheCradle-macos.dmg
```

The client is exported as a **universal** `.app`, so it runs natively on Apple
Silicon and Intel. (This requires `rendering/textures/vram_compression/import_etc2_astc`
in `clients/godot_thin_client/project.godot` — already enabled.)

`GODOT_BIN=/path/to/godot` if `godot` isn't on `PATH`; `BUILD_NUMBER=<n>` to suffix
the file names.

### Export templates

Install the templates matching the editor (`4.7.2.stable`) via the editor
(**Editor ▸ Manage Export Templates**), or by hand:

```bash
TPL="$HOME/Library/Application Support/Godot/export_templates/4.7.2.stable"
mkdir -p "$TPL"
# From Godot_v4.7.2-stable_export_templates.tpz — Windows and/or macOS entries:
unzip -o -j Godot_v4.7.2-stable_export_templates.tpz \
  'templates/windows_release_x86_64.exe' 'templates/windows_debug_x86_64.exe' \
  'templates/windows_release_x86_64_console.exe' 'templates/windows_debug_x86_64_console.exe' \
  'templates/macos.zip' 'templates/version.txt' -d "$TPL"
```

## Why these choices

- **MSVC over GNU (mingw) for Windows:** Godot's Windows editor and templates are
  MSVC builds; a GNU-ABI GDExtension in an MSVC Godot has a history of subtle
  issues, so the whole chain stays MSVC.
- **`cargo-xwin` over a Windows VM:** it downloads just the CRT/SDK and links with
  `lld-link`, so the cross-build is a normal `cargo` invocation.
- **Both packages build on one Mac:** the release reuses the exact local build
  scripts (so release ≡ local) and one Godot install exports both targets — the mac
  editor can export a Windows client.
- **The scripting sandbox uses `rquickjs` (bundled quickjs-ng):** the previous
  `quick-js`/`libquickjs-sys` C source used POSIX-only headers and would not
  cross-compile to Windows/MSVC.

## Known notes

- Neither platform is signed by a paid developer account. Windows: SmartScreen
  *More info ▸ Run anyway*. macOS: **System Settings ▸ Privacy & Security ▸ Open
  Anyway**, once — macOS 15 Sequoia removed the old right-click ▸ Open bypass, so
  that is now the only route and the package README says so.
- The macOS bundle **is ad-hoc signed** (`codesign -s -`, done inside-out in
  `build_macos.sh`: server → client `.app` → launcher → outer bundle). This is not
  notarization and does not remove the prompt; it exists because *unsigned* arm64
  binaries can fail to launch outright with "app is damaged", which offers the
  player no override at all. Godot's own export signing stays off
  (`codesign/codesign=0`) so all signing happens in one place, in one order.
  Removing the prompt entirely needs an Apple Developer ID ($99/yr) plus
  notarization — the natural next step if playtester friction warrants it.
- `server` listens only on `127.0.0.1`; a first-run firewall prompt can be allowed
  or dismissed either way.
