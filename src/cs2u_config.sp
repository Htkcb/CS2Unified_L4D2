/**
 * cs2u_config.sp -- unified KeyValues config, persistence and rollback.
 *
 * File: addons/sourcemod/configs/cs2unified/cs2unified.cfg
 *
 *   "CS2Unified"
 *   {
 *       "schema" "2"
 *       "version" "1.0.45"
 *       "settings" { "<cvar>" "<value>" ...  "menu_chat_alias" "0" "simple_mode" "0" }
 *       "env"      { "spread_tick_profile" "2" "adapted_hz" "64.00" ... }   // optional
 *   }
 *
 * 1.0.45 (docs\56 phase 2b-2): schema 1 also carried
 *   "active_preset" "<name>"  and  "presets" { "<name>" { ... } ... }
 * Those two keys are no longer written and no longer read. A file that still
 * carries them loads normally -- the block is counted, logged once as
 * CONFIG-LEGACY-PRESETS, and ignored -- because refusing an upgraded server's
 * own file would throw away every setting in it.
 *
 * Guarantees:
 *   - Load never touches a live ConVar. It parses/validates first and only
 *     then commits the settings table, so a broken file keeps the previous table.
 *   - A single invalid entry in "settings" rejects the whole persisted set
 *     (fail-closed) instead of applying a half-configured server.
 *   - Save writes a .bak of the previous file first; if ExportToFile fails the
 *     .bak is restored, so a full disk cannot destroy the last good config.
 */

#if defined _cs2u_config_included
 #endinput
#endif
#define _cs2u_config_included

#define CS2U_ABSENT "\x01"

void CS2U_ConfigPath(char[] path, int maxlen)
{
    BuildPath(Path_SM, path, maxlen, "configs/cs2unified/cs2unified.cfg");
}

/* Source's KeyValues parser does not strip a UTF-8 BOM and then reports
 * "missing {" while still returning success on a partially parsed tree. Read
 * the bytes ourselves, strip the BOM, and import from the string so a config
 * saved by an editor that adds a BOM still works. */
bool CS2U_KvImport(KeyValues kv, const char[] path)
{
    bool bom;
    bool tooLarge;
    return CS2U_KvImportInto(kv, path, g_sConfigText, sizeof(g_sConfigText), bom, tooLarge);
}

/* Buffer-taking form, so a second config file can use the same BOM tolerance
 * without sharing g_sConfigText.  menu.cfg needs it: ImportFromFile does not
 * strip a BOM, and a menu.cfg re-saved as "UTF-8 with BOM" used to fail parsing
 * (which took the auth table down with it -- see cs2u_layout.sp).
 *
 * tooLarge is the second half of that story: ReadFileString fills the buffer and
 * stops without saying so, so an oversized file used to be imported as a truncated
 * one.  A truncated cs2unified.cfg loses whichever section sits past the cut; when
 * that was "settings" the file validated as "no settings section", which is legal,
 * and CS2U_CommitSettings then cleared the persisted table.  Refusing up front
 * turns a silent settings wipe into one CONFIG-TOO-LARGE line. */
bool CS2U_KvImportInto(KeyValues kv, const char[] path, char[] buf, int bufLen,
                       bool &bomStripped, bool &tooLarge)
{
    bomStripped = false;
    tooLarge = false;

    int size = FileSize(path);
    if (size >= bufLen)
    {
        tooLarge = true;
        CS2U_Log("CONFIG-TOO-LARGE path=%s size=%d cap=%d (refused, not truncated)", path, size, bufLen);
        return false;
    }

    File f = OpenFile(path, "rb");
    if (f == null)
        return false;
    int n = ReadFileString(f, buf, bufLen, -1);
    delete f;
    if (n <= 0)
        return false;

    int off = 0;
    if (n >= 3 && buf[0] == 0xEF && buf[1] == 0xBB && buf[2] == 0xBF)
    {
        off = 3;
        bomStripped = true;
    }
    return kv.ImportFromString(buf[off]);
}

void CS2U_ConfigInit()
{
    char path[PLATFORM_MAX_PATH];
    CS2U_ConfigPath(path, sizeof(path));
    char bak[PLATFORM_MAX_PATH];
    Format(bak, sizeof(bak), "%s.bak", path);

    /* Crash window: ConfigWriteInternal renames the old file to .bak and then
     * exports. If the process dies in between, the main file is missing but the
     * .bak is the last good state -> restore it before doing anything else. */
    if (!FileExists(path) && FileExists(bak))
    {
        if (RenameFile(path, bak))
            CS2U_Log("CONFIG-RESTORED-FROM-BAK %s", path);
        else
            CS2U_Log("CONFIG-BAK-RESTORE-FAILED %s", bak);
    }

    if (!FileExists(path))
    {
        char dir[PLATFORM_MAX_PATH];
        BuildPath(Path_SM, dir, sizeof(dir), "configs/cs2unified");
        CreateDirectory(dir);
        char msg[256];
        if (CS2U_ConfigWriteInternal(false, msg, sizeof(msg)))
            CS2U_Log("CONFIG-CREATED %s", path);
        else
            CS2U_Log("CONFIG-CREATE-FAILED %s", msg);
    }

    char msg[256];
    g_bUConfigLoaded = CS2U_ConfigLoad(true, msg, sizeof(msg));

    /* A rejected main file is usually a truncated export or a hand-edit error;
     * fall back to the last good .bak once, keeping the bad file for forensics. */
    if (!g_bUConfigLoaded && FileExists(bak))
    {
        char corrupt[PLATFORM_MAX_PATH];
        Format(corrupt, sizeof(corrupt), "%s.corrupt", path);
        DeleteFile(corrupt);
        if (RenameFile(corrupt, path) && RenameFile(path, bak))
        {
            CS2U_Log("CONFIG-RECOVERED-FROM-BAK %s (corrupt kept at %s)", path, corrupt);
            g_bUConfigLoaded = CS2U_ConfigLoad(true, msg, sizeof(msg));
        }
    }

    /* 1.0.45 (docs\56 phase 2b-2): there is nothing to patch up here any more.
     * The seven CS2U_ModesEnsure* calls used to fill missing keys inside PRESET
     * tables (tracer / maxspeed / bmode / water).  Presets are gone, so the only
     * table left is `settings`, and a key it does not carry simply keeps the
     * default its owner package created with CreateConVar -- which is exactly the
     * "write the shipped default" behaviour those helpers emulated. */

    if (g_bUConfigLoaded)
        g_sUConfigError[0] = '\0';
    else
        strcopy(g_sUConfigError, sizeof(g_sUConfigError), msg);
    CS2U_Log("CONFIG-%s %s", g_bUConfigLoaded ? "OK" : "ERROR", msg);
}

void CS2U_ConfigShutdown()
{
    /* No KeyValues handle is retained between calls on purpose: the file is the
     * single source of truth and a stale handle would hide external edits. */
    g_bUConfigLoaded = false;
}

bool CS2U_ConfigReload(char[] msg, int msgLen)
{
    char detail[256];
    bool ok = CS2U_ConfigLoad(false, detail, sizeof(detail));
    if (ok)
    {
        g_bUConfigLoaded = true;
        g_sUConfigError[0] = '\0';
        /* Hot reload means "make the file take effect now", not just
         * "re-read the preset list": apply the persisted settings immediately. */
        int applied = CS2U_ApplyPersistedSettings();
        if (applied > 0)
            CS2U_ReconcileMovement();
        /* The env section travels with the same file, so a hot reload must
         * re-assert the stored tick profile too, not just the 53 settings. */
        CS2U_EnvApplyStored();
        Format(msg, msgLen, "Reloaded config: settings=%d applied=%d",
               g_iParamCount, applied);
    }
    else
    {
        /* Keep the last good tables and the "loaded" flag: a rejected file does
         * not unload the configuration that is still in effect. */
        strcopy(g_sUConfigError, sizeof(g_sUConfigError), detail);
        Format(msg, msgLen, "%s (previous tables kept)", detail);
    }
    return ok;
}

/* ---- load ---------------------------------------------------------------- */

bool CS2U_ConfigLoad(bool initial, char[] msg, int msgLen)
{
    char path[PLATFORM_MAX_PATH];
    CS2U_ConfigPath(path, sizeof(path));

    if (!FileExists(path))
    {
        Format(msg, msgLen, "config not found: %s", path);
        return false;
    }

    KeyValues probe = new KeyValues("CS2Unified");
    bool cfgBom = false;
    bool cfgTooLarge = false;
    if (!CS2U_KvImportInto(probe, path, g_sConfigText, sizeof(g_sConfigText), cfgBom, cfgTooLarge))
    {
        delete probe;
        if (cfgTooLarge)
            Format(msg, msgLen, "config too large for the %d-byte reader: %s", sizeof(g_sConfigText), path);
        else
            Format(msg, msgLen, "parse failed: %s", path);
        return false;
    }
    if (cfgBom)
        CS2U_Log("CONFIG-BOM path=%s (BOM stripped)", path);

    /* ImportFromString can succeed on a partially parsed/corrupt tree; require
     * at least one known top-level section before trusting the file.
     *
     * 1.0.45 (docs\56 phase 2b-2): `presets` is no longer a section we own, but it
     * is still a section an UPGRADED file carries -- and rejecting on it would
     * throw away every surviving setting of an existing server.  So: any of the
     * three section names proves the tree is real, and the counts below decide
     * what is used. */
    bool hasPresets = probe.JumpToKey("presets");
    if (hasPresets) probe.Rewind();
    bool hasSettings = probe.JumpToKey("settings");
    if (hasSettings) probe.Rewind();
    bool hasEnv = probe.JumpToKey("env");
    if (hasEnv) probe.Rewind();
    if (!hasPresets && !hasSettings && !hasEnv)
    {
        delete probe;
        Format(msg, msgLen, "config rejected: no settings/env sections (corrupt file?)");
        return false;
    }

    bool settingsOk = CS2U_ValidateSettings(probe);
    probe.Rewind();

    /* Fail-closed on the ONE table that still means something: a settings block
     * with a bad value rejects the file whole (live values and the previous table
     * are kept). Preset blocks are not validated -- they are not read. */
    if (!settingsOk)
    {
        delete probe;
        Format(msg, msgLen, "config rejected (settings invalid)");
        return false;
    }

    char alias[8];
    char simple[8];
    alias[0] = '\0';
    simple[0] = '\0';
    if (probe.JumpToKey("settings"))
    {
        probe.GetString("menu_chat_alias", alias, sizeof(alias), "");
        probe.GetString("simple_mode", simple, sizeof(simple), "");
        probe.Rewind();
    }
    delete probe;

    /* Commit phase: re-import so the navigation state is clean. */
    KeyValues kv = new KeyValues("CS2Unified");
    if (!CS2U_KvImport(kv, path))
    {
        delete kv;
        Format(msg, msgLen, "second parse failed: %s", path);
        return false;
    }

    /* An upgraded file still carries the old preset block. Say how many, once, so
     * an operator who wonders where the presets went gets a line that names the
     * file and the version -- and so the loader cannot silently look like it
     * loaded something it did not. */
    if (hasPresets)
        CS2U_Log("CONFIG-LEGACY-PRESETS sections=%d ignored (presets removed in %s; settings are the only persisted table)",
                 CS2U_CountSections(kv, "presets"), CS2U_VERSION);

    /* A file that PARSED but carries no settings section is either a hand edit or a
     * truncation.  Clearing the table here (the old behaviour) is what turned a file
     * cut short in the presets into "every persisted setting is gone": the missing
     * section is legal, so validation passed and CommitSettings wiped the table.
     * Keep the table and say so; deleting the file stays the way to reset on purpose. */
    if (hasSettings)
        CS2U_CommitSettings(kv, settingsOk);
    else
        CS2U_Log("CONFIG-WARN-NO-SETTINGS %s (persisted table kept; delete the file to reset)", path);
    /* 1.0.12: the tick adaptation ("env" section).  Soft-fail on purpose --
     * one malformed aux key must not reject the 53 settings above. */
    CS2U_EnvLoadFromConfig(kv);
    delete kv;

    if (alias[0] != '\0' && g_cvUMenuChatAlias != null)
        SetConVarInt(g_cvUMenuChatAlias, StringToInt(alias) != 0 ? 1 : 0);
    if (simple[0] != '\0' && g_cvUSimpleMode != null)
        SetConVarInt(g_cvUSimpleMode, StringToInt(simple) != 0 ? 1 : 0);

    Format(msg, msgLen, "%s: settings=%s env=%s legacy_presets=%s",
           initial ? "initial load" : "reload",
           settingsOk ? "accepted" : "rejected",
           hasEnv ? "read" : "absent",
           hasPresets ? "ignored" : "none");
    return true;
}

/* How many subsections a block carries.  Used only for the legacy-preset log line:
 * the number is what tells an operator "your file still has 7 presets in it", so it
 * has to be counted rather than assumed, and it must not cost the commit pass a
 * second walk over the tree. */
int CS2U_CountSections(KeyValues kv, const char[] section)
{
    if (!kv.JumpToKey(section))
        return 0;
    int n = 0;
    if (!kv.GotoFirstSubKey())
    {
        kv.Rewind();
        return 0;
    }
    do { n++; } while (kv.GotoNextKey());
    kv.Rewind();
    return n;
}

bool CS2U_ValidateSettings(KeyValues kv)
{
    if (!kv.JumpToKey("settings"))
        return true;   /* no persisted settings is valid (fresh install) */

    bool ok = true;
    for (int i = 0; i < g_iParamCount; i++)
    {
        char value[CS2U_VALUE_LEN];
        kv.GetString(g_sParamCvar[i], value, sizeof(value), CS2U_ABSENT);
        if (StrEqual(value, CS2U_ABSENT))
            continue;

        /* The "MISSING" sentinel is not a value: it means the build that wrote the
         * file could not resolve this ConVar.  Skipping it (instead of failing the
         * value check) is what keeps one legacy key from rejecting the whole file,
         * which is the same trade the unregistered-ConVar skip below makes. */
        if (StrEqual(value, "MISSING"))
        {
            CS2U_Log("CONFIG-SKIP-MISSING-SENTINEL %s (value from an older build ignored)", g_sParamCvar[i]);
            continue;
        }

        /* A parameter whose ConVar is not registered in this build cannot be
         * applied at all, so skip that one key instead of rejecting the file.
         * Rejecting it traded one unusable parameter for every other setting
         * on the server (docs/06 L33).  The loop no longer stops at the first
         * failure either, so one load reports every bad key. */
        if (FindConVar(g_sParamCvar[i]) == null)
        {
            CS2U_Log("CONFIG-SKIP-SETTING %s (ConVar not registered in this build)", g_sParamCvar[i]);
            continue;
        }

        /* 1.0.76 (player-release): cs1.6 was removed from the movement source.
         * An old file with 2 is migrated to cs2 (1) here, once, with one log line;
         * CS2U_CommitSettings() stores the migrated value so every later apply/save
         * sees 1.  Rejecting it would fail the whole settings table. */
        if (StrEqual(g_sParamCvar[i], "cs2u_movement_source", false)
            && StrEqual(value, "2", false))
        {
            CS2U_Log("SOURCE-MIGRATE cs2u_movement_source 2 -> 1 (cs1.6 source removed in %s)",
                     CS2U_VERSION);
            continue;
        }

        float parsed;
        char err[160];
        if (!CS2U_ParamValidate(i, value, parsed, err, sizeof(err)))
        {
            CS2U_Log("CONFIG-BAD-SETTING %s", err);
            ok = false;
        }
    }
    /* 1.0.46 (docs\65 §7): a settings table written before the movement master
     * switches left the managed list still carries them.  They are not "invalid"
     * (the loop above only reads managed names, so nothing rejects the file) but
     * silently ignoring two keys an operator can see in the file is how "it keeps
     * resetting my value" reports start.  One line per key, by name. */
    kv.Rewind();
    if (kv.JumpToKey("settings"))
    {
        char probe[64];
        kv.GetString("cs2movement_enable", probe, sizeof(probe), CS2U_ABSENT);
        if (!StrEqual(probe, CS2U_ABSENT))
            CS2U_Log("CONFIG-LEGACY-SWITCH cs2movement_enable=%s ignored (owned by cs2u_movement_source since %s)",
                     probe, CS2U_VERSION);
        kv.GetString("cs16movement_enable", probe, sizeof(probe), CS2U_ABSENT);
        if (!StrEqual(probe, CS2U_ABSENT))
            CS2U_Log("CONFIG-LEGACY-SWITCH cs16movement_enable=%s ignored (owned by cs2u_movement_source since %s)",
                     probe, CS2U_VERSION);
    }
    kv.Rewind();
    return ok;
}

void CS2U_CommitSettings(KeyValues kv, bool settingsOk)
{
    for (int i = 0; i < g_iParamCount; i++)
    {
        g_bPersistPresent[i] = false;
        g_sPersistValue[i][0] = '\0';
    }

    if (!settingsOk)
        return;
    if (!kv.JumpToKey("settings"))
        return;

    for (int i = 0; i < g_iParamCount; i++)
    {
        char value[CS2U_VALUE_LEN];
        kv.GetString(g_sParamCvar[i], value, sizeof(value), CS2U_ABSENT);
        /* CS2U_ABSENT (key not in the file) and the legacy "MISSING" sentinel both
         * mean "no value for this parameter".  Files written by an older build can
         * still carry the sentinel; treating it as absent lets such a file heal
         * instead of being rejected as a bad value on every load. */
        if (StrEqual(value, CS2U_ABSENT))
            continue;
        if (StrEqual(value, "MISSING"))
        {
            CS2U_Log("CONFIG-SKIP-MISSING-SENTINEL %s (value from an older build ignored)", g_sParamCvar[i]);
            continue;
        }
        /* 1.0.76 (player-release): keep the migrated value in the in-memory table
         * so the next apply/save writes 1 instead of re-migrating 2 forever. */
        if (StrEqual(g_sParamCvar[i], "cs2u_movement_source", false)
            && StrEqual(value, "2", false))
            strcopy(value, sizeof(value), "1");
        strcopy(g_sPersistValue[i], CS2U_VALUE_LEN, value);
        g_bPersistPresent[i] = true;
    }
    kv.Rewind();
}

/* Persisted values must track every successful write; the map-change timer
 * re-applies this in-memory table, so a stale table would silently undo an
 * admin's preset on the next changelevel. */
void CS2U_CapturePersisted()
{
    for (int i = 0; i < g_iParamCount; i++)
    {
        if (!CS2U_ParamExists(i))
        {
            /* An unregistered ConVar has no value to persist.  Capturing the
             * "MISSING" sentinel here marked the slot present with a value that can
             * never validate, and ApplyPersistedSettings refuses the WHOLE table
             * when one entry is invalid -- so a single half-loaded module silently
             * stopped every other persisted setting from being applied. */
            g_bPersistPresent[i] = false;
            g_sPersistValue[i][0] = '\0';
            continue;
        }

        CS2U_ParamRaw(i, g_sPersistValue[i], CS2U_VALUE_LEN);
        g_bPersistPresent[i] = true;
    }
}

/* Single-parameter edits (menu / sm_cs2u_set) must be durable immediately:
 * otherwise the next changelevel re-applies the older persisted table and the
 * edit disappears without an error. Persist the live table and report failure. */
bool CS2U_PersistLive(char[] msg, int msgLen)
{
    /* Write first, then update the in-memory table. If the write fails the old
     * table remains, so the next map reverts the change instead of silently
     * keeping a value that is not on disk. */
    bool ok = CS2U_ConfigWriteInternal(true, msg, msgLen);
    if (ok)
        CS2U_CapturePersisted();
    return ok;
}

int CS2U_ApplyPersistedSettings()
{
    int present = 0;
    int unregistered = 0;
    int invalid = 0;
    char err[160];
    float parsed;

    for (int i = 0; i < g_iParamCount; i++)
    {
        if (!g_bPersistPresent[i])
            continue;
        present++;

        /* 2026-12-11 (docs\54 D2, the split's blast radius): 37 of the 52
         * managed parameters are created by cs2movement.smx.  When that package
         * is absent they are not "invalid values" -- they are parameters whose
         * owner is not loaded.  CS2U_ValidateSettings (:393) already skips that
         * case; this loop counted
         * it as invalid and then refused the WHOLE table, so one missing plugin
         * also stopped the 15 feel / management settings from being applied.
         * Same trade, same reason, the one place that had been missed. */
        if (FindConVar(g_sParamCvar[i]) == null)
        {
            unregistered++;
            continue;
        }
        if (!CS2U_ParamValidate(i, g_sPersistValue[i], parsed, err, sizeof(err)))
        {
            CS2U_Log("PERSIST-INVALID %s", err);
            invalid++;
        }
    }
    if (unregistered > 0)
        CS2U_Log("PERSIST-SKIP-UNREGISTERED n=%d (owner package not loaded; the keys stay in the file)",
                 unregistered);
    if (invalid > 0)
    {
        CS2U_Log("PERSIST-REJECT present=%d invalid=%d (nothing applied)", present, invalid);
        return 0;
    }

    CS2U_Log("PERSIST-SCAN present=%d params=%d (applying)", present, g_iParamCount);

    /* Re-applying the file is not an operator action: it must not move the undo
     * point, or every changelevel would silently redefine "undo" as "the values
     * before this map" (docs\59 section 2 item 3). */
    g_bSnapSuppressed = true;
    int applied = 0;
    for (int i = 0; i < g_iParamCount; i++)
    {
        if (!g_bPersistPresent[i])
            continue;
        /* Same skip in the apply loop: without it every unregistered key wrote
         * its own PERSIST-SET-FAILED line and `applied` stopped meaning
         * "values that really landed". */
        if (FindConVar(g_sParamCvar[i]) == null)
            continue;
        if (CS2U_ParamSet(i, g_sPersistValue[i], err, sizeof(err)))
            applied++;
        else
            CS2U_Log("PERSIST-SET-FAILED %s", err);
    }
    g_bSnapSuppressed = false;

    /* 1.0.52 (docs\70): the replicated ratio must match whatever the seven feel
     * cvars ended up as -- a changelevel re-applies the table without going
     * through the menu, and a stale ratio would move every client's bullets. */
    CS2U_PublishAimRatio();

    return applied;
}

/* 2026-12-11 (docs\54 D4): the catch-up path for the engine package arriving
 * AFTER this plugin -- `sm plugins load cs2movement`, a first load refused by
 * the DHooks gate and then fixed, or any load order other than alphabetical.
 * Everything below ran once at boot against a link that was down, and none of
 * it re-runs on its own:
 *   - the persisted table (cs2u_core.sp:262 -- the only apply a hibernating
 *     server is guaranteed to reach);
 *   - the weapon-table cache (cs2u_weapon.sp:122, 18 shipped defaults);
 *   - the stored tick adaptation (cs2u_env.sp:583).
 * Same functions, same order as the boot path, so "late" ends up equal to
 * "normal" instead of merely close.  Called from OnLibraryAdded, which fires
 * only in the late case: on a normal boot the package registers its library
 * before this plugin exists, so there is nothing to catch up on. */
void CS2U_EngineLinkCatchUp()
{
    int applied = CS2U_ApplyPersistedSettings();
    if (applied > 0)
    {
        CS2U_ReconcileMovement();
        CS2UE_MoveCheckSlideReadiness("late-package");
        CS2U_Log("PERSIST-LATE params=%d (package arrived after boot)", applied);
    }
    /* The weapon page cached the shipped defaults while the table was
     * unreachable; the engine now owns a real table. */
    CS2U_WeaponRefresh();
    /* The tick adaptation is not one of the managed settings, so nothing else
     * puts it back. */
    CS2U_EnvApplyStored();
}

/* ---- save ---------------------------------------------------------------- */

/* 1.0.45 (docs\56 phase 2b-2): save has ONE meaning now -- write the 53 live
 * values into `settings`.  The old signature took an optional preset name and,
 * with one, also overwrote that preset's entries; presets are gone, so the name
 * parameter went with them and a name typed at the command is answered by the
 * command instead of being silently ignored here. */
bool CS2U_ConfigSave(int client, char[] msg, int msgLen)
{
    /* Write first, then take the in-memory copy (MED-04). */
    if (!CS2U_ConfigWriteInternal(true, msg, msgLen))
    {
        char detail[256];
        CS2U_ConfigLoad(false, detail, sizeof(detail));
        return false;
    }

    CS2U_CapturePersisted();
    CS2U_ActionLog("save settings=%d by=%d", g_iParamCount, client);

    char path[PLATFORM_MAX_PATH];
    CS2U_ConfigPath(path, sizeof(path));
    Format(msg, msgLen, "Saved %d parameters to %s", g_iParamCount, path);
    return true;
}

bool CS2U_ConfigWriteInternal(bool includeSettings, char[] msg, int msgLen)
{
    char path[PLATFORM_MAX_PATH];
    CS2U_ConfigPath(path, sizeof(path));

    KeyValues kv = new KeyValues("CS2Unified");
    /* schema 2 = "settings is the only table" (1.0.45, docs\56 phase 2b-2).  The
     * number is informational: the loader keys off which sections are present,
     * because a file written by 1.0.45 and a file written by this build have to be
     * readable by the same code. */
    kv.SetString("schema", "2");
    kv.SetString("version", CS2U_VERSION);

    if (!kv.JumpToKey("settings", true))
    {
        delete kv;
        Format(msg, msgLen, "cannot create settings section");
        return false;
    }
    if (includeSettings)
    {
        for (int i = 0; i < g_iParamCount; i++)
        {
            /* Never write the "MISSING" sentinel: a parameter whose ConVar is not
             * registered in this build has no value to record, and the sentinel it
             * used to record became a permanently invalid entry for every later
             * build that does register the ConVar. */
            if (!CS2U_ParamExists(i))
                continue;

            char raw[CS2U_VALUE_LEN];
            CS2U_ParamRaw(i, raw, sizeof(raw));
            kv.SetString(g_sParamCvar[i], raw);
        }
    }
    kv.SetString("menu_chat_alias", g_cvUMenuChatAlias != null && GetConVarBool(g_cvUMenuChatAlias) ? "1" : "0");
    kv.SetString("simple_mode", g_cvUSimpleMode != null && GetConVarBool(g_cvUSimpleMode) ? "1" : "0");
    kv.GoBack();

    /* 1.0.12 "env" section: the tick adaptation.  Written only when one is in
     * effect, so an untouched server's config keeps exactly its 1.0.11 shape. */
    if (g_bEnvPersist && kv.JumpToKey("env", true))
    {
        char num[CS2U_VALUE_LEN];
        Format(num, sizeof(num), "%d", g_iEnvPersistProfile);
        kv.SetString("spread_tick_profile", num);
        Format(num, sizeof(num), "%.2f", g_fEnvPersistHz);
        kv.SetString("adapted_hz", num);
        kv.SetString("adapted_at", g_sEnvPersistAt);
        kv.GoBack();
    }

    /* Backup-then-write. RenameFile(newpath, oldpath). */
    char bak[PLATFORM_MAX_PATH];
    Format(bak, sizeof(bak), "%s.bak", path);
    bool hadFile = FileExists(path);
    if (hadFile)
    {
        DeleteFile(bak);
        if (!RenameFile(bak, path))
            CS2U_Log("CONFIG-BACKUP-FAILED %s", path);
    }

    bool ok = kv.ExportToFile(path);
    delete kv;

    if (!ok)
    {
        if (hadFile && FileExists(bak))
        {
            DeleteFile(path);
            RenameFile(path, bak);
            CS2U_Log("CONFIG-ROLLBACK restored=%s", path);
        }
        Format(msg, msgLen, "write failed: %s", path);
        return false;
    }
    return true;
}

/* ---- snapshot / rollback ------------------------------------------------- */

/* 1.0.45 (docs\56 phase 2b-2): the snapshot is the 53 values, nothing else.  It
 * used to also remember a preset NAME so a rollback could restore the "active
 * preset" label -- with the label gone, restoring values is the whole job. */
void CS2U_Snapshot()
{
    for (int i = 0; i < g_iParamCount; i++)
        CS2U_ParamRaw(i, g_sSnapValue[i], CS2U_VALUE_LEN);
    g_bSnapValid = true;
}

bool CS2U_Rollback(char[] msg, int msgLen)
{
    if (!g_bSnapValid)
    {
        Format(msg, msgLen, "no snapshot yet: change a parameter first (every edit snapshots the previous 53 values)");
        return false;
    }

    int restored = 0;
    char err[160];
    /* Restoring the snapshot must not take a new one -- otherwise a rollback would
     * leave "the state before the rollback" as the next undo point and the operator
     * could never get back. */
    g_bSnapSuppressed = true;
    for (int i = 0; i < g_iParamCount; i++)
    {
        if (CS2U_ParamSet(i, g_sSnapValue[i], err, sizeof(err)))
            restored++;
        else
            CS2U_Log("ROLLBACK-SET-FAILED %s", err);
    }
    g_bSnapSuppressed = false;

    CS2U_ReconcileMovement();
    CS2U_ActionLog("rollback restored=%d", restored);

    /* A rollback that is silently undone by the next changelevel would not be a
     * rollback: persist the restored state as the new settings. */
    char persistMsg[256];
    bool persisted = CS2U_ConfigWriteInternal(true, persistMsg, sizeof(persistMsg));
    if (persisted)
        CS2U_CapturePersisted();
    else
        CS2U_Log("ROLLBACK-PERSIST-FAILED %s", persistMsg);

    if (!persisted)
    {
        Format(msg, msgLen, "Rolled back %d parameters in memory, but persistence failed (%s); the next map will re-apply the older settings", restored, persistMsg);
        return false;
    }

    Format(msg, msgLen, "Rolled back %d parameters to the last stable snapshot", restored);
    return true;
}
