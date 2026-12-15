<p align="center"><img src=".github/assets/banner.png" alt="CS2Unified_L4D2" width="100%"></p>

# CS2Unified_L4D2

**English** | [简体中文](README.zh-CN.md)

A SourceMod plugin suite for **Left 4 Dead 2 on Windows**: CS2-style weapon feel (recoil, ballistics, spread), CS2 and CS 1.6-style movement, and a unified bilingual admin menu with persistent configuration and diagnostics.

Current version: **1.0.82**. This is the public snapshot; internal development notes, runtime captures, handover files and private commit history are not part of it.

> [Releases](https://github.com/Htkcb/CS2Unified_L4D2/releases) · [Documentation](docs/README.md) · [Changelog](CHANGELOG.md)

---

## 1. What is included

**All three SourceMod plugins must be installed together and kept at the same release:**

| Plugin | Version | Purpose |
|---|---|---|
| `cs2feel.smx` | 0.5.7-m11 | Feel engine: recoil, spread, per-shot ballistics data and read-only sampling APIs |
| `cs2movement.smx` | 0.5.9 | Movement engine: per-player speed, crouch/slide, injury/water slowdown, CS 1.6 movement model and KZ assists |
| `cs2unified.smx` | 1.0.82 | Management: eight menu contexts, 59 managed parameters, persistence/rollback, layer diagnostics, server-side tracers |

The tree also contains:

- `configs/` — feel data, movement tables, weapon speed tables, the managed-config template and menu layout;
- `gamedata/` — Windows L4D2 signatures and offsets;
- `addon/cs2feel_r2_plugin.vpk` — data-layer weapon scripts that must be deployed with the plugins;
- `client/` and `client_src/` — an **optional** native client module plus external launcher (binaries and source) that makes predicted bullet decals follow the server ballistics in split mode;
- `tools/` — build, static verification, sensitive-data scan, packaging, deployment, removal and admin-list generation;
- `tests/` — a public subset of runtime smoke/measurement suites.

The management plugin no longer embeds the engines, and **one-click presets have been removed**. Parameters are edited individually and persisted immediately; legacy preset blocks in old configs are only read for compatibility. The first row of the menu root selects the movement source: `cs2`, `cs1.6` or vanilla.

## 2. Requirements

- Left 4 Dead 2 **Windows** dedicated or local listen server (Linux is unsupported);
- SourceMod **1.12** and MetaMod:Source 1.12;
- **DHooks** (hard dependency of `cs2movement.smx`; the plugin refuses to load without it and logs why);
- SourceMod 1.12's `spcomp.exe` plus its `include/` folder for source builds;
- Zig 0.14.1 (`x86-windows-gnu` target) for the optional client binaries.

The server plugins use native detours and game memory structures; game updates can invalidate signatures. Use them only on `-insecure` or self-hosted servers you are allowed to manage, test on a staging server, and keep backups. This repository makes no promise of compatibility with VAC-enabled servers.

## 3. Building from source

### 3.1 Server plugins (three `.smx` files)

```powershell
# Provide spcomp.exe via -CompilerPath, $env:CS2U_SPCOMP, the sibling Left 4 Dead 2 layout, or PATH
powershell -ExecutionPolicy Bypass -File .\tools\build.ps1 `
  -CompilerPath "<SPCOMP>" -StrictWarnings
```

Outputs: `build/cs2unified.smx`, `build/cs2movement.smx`, `build/cs2feel.smx`.

The committed `src/` tree is the complete public snapshot; building it requires **no** sibling private repositories. `tools/build.ps1` does not run an upstream sync. Maintainers regenerate `src/` when updating upstream sources, review the diff, and commit it to the public tree.

### 3.2 Static acceptance and sensitive-data scan

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1 -CompilerPath "<SPCOMP>"
# expected footer: VERIFY PASS (349 checks)

powershell -ExecutionPolicy Bypass -File .\tools\scan_sensitive.ps1
# expected: SENSITIVE-SCAN PASS

powershell -ExecutionPolicy Bypass -File .\tools\ci.ps1 -CompilerPath "<SPCOMP>"
# scan + three-plugin compile + 349 static contracts, one exit code
```

`verify.ps1` recompiles all three targets; any compile error or warning (with `-StrictWarnings`) fails the gate. The private upstream-sync check is replaced by a public source-snapshot completeness check; the split-plugin, interface, menu, config and tooling checks remain.

### 3.3 Optional client component

```powershell
powershell -ExecutionPolicy Bypass -File .\client_src\cs2u_client\build.ps1 `
  -Zig "<ZIG_EXE>" -OutDir .\client\bin
```

This overwrites `client/bin/cs2u_client.dll` and `client/bin/cs2u_launch.exe`. Both binaries are tracked distribution files built from the matching public source; you can also use the checked-in versions. See [客户端组件](docs/04_客户端组件.md) for usage and risks (Chinese document).

## 4. Installing

### 4.1 Script deployment (recommended; stop the server first)

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>" -DryRun
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>"
```

`<DS_DIR>` is the directory containing `srcds.exe` and `left4dead2\`. Every overwritten file is backed up under `_backup/<timestamp>/` and listed in `install-manifest.csv`. Pass `-GameDir` or set `CS2U_DS_DIR`; no real server path is committed.

### 4.2 Manual install

Copy these files to the matching server paths:

```text
left4dead2/addons/sourcemod/plugins/             cs2feel.smx, cs2movement.smx, cs2unified.smx
left4dead2/addons/sourcemod/gamedata/            l4d2_cs2feel.txt, cs2movement.txt, cs16movement.txt
left4dead2/addons/sourcemod/configs/cs2feel/     all files
left4dead2/addons/sourcemod/configs/             cs2movement_weapons.cfg, cs16movement_weapons.cfg
left4dead2/addons/sourcemod/configs/cs2unified/  cs2unified.cfg, menu.cfg, cs16_pure.cfg
left4dead2/cfg/sourcemod/cs2movement.cfg
left4dead2/addons/cs2feel_r2_plugin.vpk
```

Disable the old standalone `cs2feel_core.smx` before installing this set. If an old monolithic `cs2unified.smx` is present, replace it together with the other two plugins. After startup, `sm plugins list` should show all three with no `[FAILED]`, and `sm_cs2u_status` should report the `dhooks / feel / movement / cs16 / management` layer table.

## 5. Usage

- Type `!cs2u` in chat to open the admin menu (`ADMFLAG_GENERIC`; ROOT includes it).
- Pick the movement source on the root page; select a value row to cycle its value, which persists immediately.
- Common commands:
  - `sm_cs2u_status` — layer table and current state;
  - `sm_cs2u_save` — save all managed values;
  - `sm_cs2u_reload` — re-read config and `menu.cfg`;
  - `sm_cs2u_rollback` — restore the pre-first-edit snapshot of this session;
  - `sm_cs2u_set <cvar> <value>` — validated single write with persistence;
  - `sm_cs2u_menudump` (ROOT) — dump the menu layout.

See the Chinese documentation index: [docs](docs/README.md).

## 6. Runtime verification

Runtime tests require an L4D2 Windows dedicated server with SourceMod 1.12 and DHooks. Supply the local environment through variables; no real host, path or password is committed:

```powershell
$env:CS2U_DS_DIR        = "<DS_DIR>"
$env:CS2U_DS_HOST       = "<DS_HOST>"
$env:CS2U_DS_PORT       = "27016"
$env:CS2U_RCON_PASSWORD = "<RCON_PASSWORD>"

powershell -ExecutionPolicy Bypass -File .\tests\water_runtime.ps1
```

Public CI runs the static gate only because hosted runners have no game server.

## 7. Public-repository hygiene

- Never commit real tokens, keys, accounts, email addresses, SteamIDs, host/IP values, internal domains, personal absolute paths, database connection strings or RCON secrets.
- Use placeholders such as `<DS_DIR>`, `<DS_HOST>`, `<SPCOMP>`, `<GAME_DIR>`, `<CLIENT_DIR>`, `<ZIG_EXE>` or environment variables.
- Do not commit `build/`, `dist/`, `_backup/`, runtime results, logs, `.env` files or local credential files.
- Run `tools/scan_sensitive.ps1` and `tools/verify.ps1` before opening a pull request.

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Third-party provenance is in [NOTICE](NOTICE). The project is released under **GNU GPL-3.0** ([LICENSE](LICENSE)). cs2feel is the project author's own work and is confirmed by the author to be released with this project under GPL-3.0.

---

Not affiliated with, sponsored by or endorsed by Valve Corporation or AlliedModders LLC. Left 4 Dead 2, Counter-Strike 2, Steam, SourceMod and MetaMod are trademarks or names of their respective owners.
