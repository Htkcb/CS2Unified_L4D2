<p align="center"><img src=".github/assets/banner.png" alt="CS2Unified_L4D2" width="100%"></p>

# CS2Unified_L4D2 · Player Edition

**English** | [简体中文](README.zh-CN.md)

A SourceMod plugin suite for **Left 4 Dead 2 on Windows**: CS2-style weapon feel (recoil, ballistics, spread) and CS2-style movement for L4D2, with a unified bilingual admin menu, persistent configuration and status diagnostics.

This is the **Player Edition 1.0.86** (`PLAYER-RELEASE-TRIM`). Compared with the `main` development line it removes development diagnostics, debug switches, per-tick trace logs and measurement hooks. The public repository holds independently buildable source, tooling and release artifacts; private development notes, runtime captures and handover files are not included.

> [GitHub Releases](https://github.com/Htkcb/CS2Unified_L4D2/releases) · [Documentation](docs/README.md) · [Changelog](CHANGELOG.md) · [PLAYER-RELEASE trim record](docs/release/PLAYER_RELEASE.md)
>
> **Version note:** the legacy tag `v1.0.82` is a retained development-line snapshot and **not** a player release. Use the `v1.0.86-player` Release for the Player Edition. See [the v1.0.82 development-snapshot notice](docs/release/LEGACY_V1.0.82_DEV_SNAPSHOT.md).

---

## 1. What is included

**Install all three SourceMod plugins together, from the same release:**

| Plugin | Version | Purpose |
|---|---|---|
| `cs2feel.smx` | 0.5.7-m11 | Feel engine: recoil, spread, per-shot ballistics data and read-only sampling APIs |
| `cs2movement.smx` | 0.5.9 | Movement engine: per-player speed, crouch/slide, injury/water slowdown, and the base used by jump/bhop assists |
| `cs2unified.smx` | 1.0.86 | Management: seven menu contexts, 45 managed parameters, persistence/rollback, layer diagnostics, server-side tracers |

The repository also contains:

- `configs/` — feel data, movement config, weapon speed tables, the managed-config template and menu layout;
- `gamedata/` — Windows L4D2 signatures and offsets;
- `addon/cs2feel_r2_plugin.vpk` — data-layer weapon scripts that must be deployed with the plugins;
- `client/` and `client_src/` — an **optional** native client module plus external launcher (binaries and source);
- `tools/` — release build, static verification, hygiene scan, player packaging, source-tree deployment and removal;
- `tests/` — a public subset of runtime suites;
- `docs/` — player-facing guides and the [trim record](docs/release/PLAYER_RELEASE.md).

### Trimmed from the `main` development line

- Removed development commands: `sm_cs2u_diag`, `sm_cs2u_menudump`, `sm_cs2u_menuruler`, `sm_cs2u_menusel`, CS 1.6 measurement/injection commands and self-tests;
- Removed debug/measurement cvars, per-tick trace logs, menu diagnostic rows and development switches;
- Removed the separate CS 1.6 movement-model menu and its weapon-table page: **8 → 7 menu contexts**, **59 → 45 managed parameters**;
- Movement source is `vanilla / cs2` only; a legacy `cs1.6` value migrates to `cs2`;
- Duck-pop and bhop assists remain and work on the `cs2` movement source; their underlying knobs use `cs16movement_*` cvars;
- See [docs/release/PLAYER_RELEASE.md](docs/release/PLAYER_RELEASE.md) (Chinese) for the full trim list and retained items.

**Not included:** one-click presets, Linux support, VAC or third-party platform compatibility guarantees. **Kept:** the optional native client module and injector binaries ([client component](docs/04_客户端组件.md)).

## 2. Requirements

- Left 4 Dead 2 **Windows** dedicated server or local listen server;
- SourceMod **1.12**, MetaMod:Source 1.12;
- **DHooks** (hard dependency of `cs2movement.smx`);
- SourceMod 1.12 `spcomp.exe` plus its `include/` folder for source builds;
- Zig 0.14.1 (`x86-windows-gnu` target) for the optional client binaries.

The server plugins use native detours and game memory structures; game updates may invalidate gamedata signatures. Test on a staging server, keep backups, and use them only on `-insecure` or self-hosted servers you are allowed to manage. No compatibility with VAC-enabled servers is promised.

## 3. Building from source

```powershell
# Release build: -E turns warnings into errors, scans for removed instrumentation
powershell -ExecutionPolicy Bypass -File .\tools\build_release.ps1 `
  -CompilerPath "<SPCOMP>"

# Static acceptance (348 checks; compiles the three plugins first)
powershell -ExecutionPolicy Bypass -File .\tools\verify.ps1 -CompilerPath "<SPCOMP>"

# Hygiene scan + static acceptance + release build
powershell -ExecutionPolicy Bypass -File .\tools\ci.ps1 -CompilerPath "<SPCOMP>"
```

Outputs: `build/cs2unified.smx`, `build/cs2movement.smx`, `build/cs2feel.smx`. The committed `src/` tree is the complete public snapshot; no sibling repository is required.

Optional client component:

```powershell
powershell -ExecutionPolicy Bypass -File .\client_src\cs2u_client\build.ps1 `
  -Zig "<ZIG_EXE>" -OutDir .\client\bin
```

This rebuilds and overwrites `client/bin/cs2u_client.dll` and `client/bin/cs2u_launch.exe`.

## 4. Install and uninstall

The release asset is a **runtime-only** player bundle: `left4dead2/`, the optional `client/`, `INSTALL.md`, `LICENSE`, `NOTICE` and the README files.

### Manual install (release-package users)

1. Stop the server and back up `left4dead2/addons` and `left4dead2/cfg`;
2. Extract the package and copy the contents of `left4dead2/` into the server at the same paths;
3. Disable the old standalone `cs2feel_core.smx`; do not run it alongside this package's `cs2feel.smx`;
4. Start the server, confirm all three plugins loaded with no `[FAILED]`, and run `sm_cs2u_status`.

The complete file list and expected log lines are in [INSTALL_TEMPLATE.md](tools/INSTALL_TEMPLATE.md) (shipped as `INSTALL.md`) and [部署与回滚](docs/02_部署与回滚.md) (Chinese).

### Deploy from the source repository

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>" -DryRun
powershell -ExecutionPolicy Bypass -File .\tools\deploy.ps1 -GameDir "<DS_DIR>"
```

`<DS_DIR>` is the directory containing `srcds.exe`; `CS2U_DS_DIR` is also accepted. Every overwritten file is backed up under `_backup/<timestamp>/`. Preview or apply rollback with:

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>"
powershell -ExecutionPolicy Bypass -File .\tools\uninstall.ps1 -GameDir "<DS_DIR>" -Apply
```

### Uninstall a manual player-package install

Stop the server; remove `cs2feel.smx`, `cs2movement.smx`, `cs2unified.smx`, their three gamedata files, the shipped configs and `cs2movement.cfg`; restore backups if any. Remove `addon/cs2feel_r2_plugin.vpk` if unused. The optional client folder lives outside the game directory and can be deleted as a whole.

## 5. Usage

- Type `!cs2u` in chat to open the admin menu (`ADMFLAG_GENERIC`; ROOT includes it).
- The root "Movement source" row cycles between `vanilla` and `cs2` and persists immediately.
- Common commands: `sm_cs2u_status`, `sm_cs2u_save`, `sm_cs2u_reload`, `sm_cs2u_rollback`, `sm_cs2u_set <cvar> <value>`, `sm_cs2u_weapons`.
- Development commands such as `sm_cs2u_menudump`, `sm_cs2u_diag` and `sm_cs16_stats` are removed in the player build; legacy preset commands only print a removed notice.
- Configuration and menu details: [docs/01_配置与参数.md](docs/01_配置与参数.md) (Chinese).

## 6. Verification and runtime

Runtime tests require an L4D2 Windows dedicated server with SourceMod 1.12 and DHooks. Supply the local environment through variables; no real host, path or password is committed:

```powershell
$env:CS2U_DS_DIR        = "<DS_DIR>"
$env:CS2U_DS_HOST       = "<DS_HOST>"
$env:CS2U_DS_PORT       = "27016"
$env:CS2U_RCON_PASSWORD = "<RCON_PASSWORD>"
```

See [docs/03_验证与运行.md](docs/03_验证与运行.md) for the public test entries and limits. Public CI runs the static scan, verification and release build; live dedicated-server smoke tests are run separately on a local environment.

## 7. Public hygiene and licensing

- Never commit real tokens, keys, accounts, email addresses, SteamIDs, host/IP values, internal domains, personal absolute paths, database connection strings or RCON secrets.
- Use placeholders such as `<DS_DIR>`, `<DS_HOST>`, `<SPCOMP>`, `<GAME_DIR>`, `<ZIG_EXE>`, `<CLIENT_DIR>` or environment variables.
- Do not commit `build/`, `dist/`, `_backup/`, runtime results, `.env`, local credentials or editor directories.
- Run `tools/scan_sensitive.ps1` and `tools/ci.ps1` before contributing.

See [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Third-party provenance is in [NOTICE](NOTICE). The project is released under **GNU GPL-3.0** ([LICENSE](LICENSE)); **cs2feel is the project author's own work, confirmed by the author as released with this project under GPL-3.0**. The data-layer VPK contains modified Valve weapon scripts; check the applicable terms before redistributing.

---

Not affiliated with, sponsored by or endorsed by Valve Corporation or AlliedModders LLC. Left 4 Dead 2, Counter-Strike 2, Steam, SourceMod and MetaMod are trademarks or names of their respective owners.
