/**
 * cs2u_core.sp -- unified lifecycle, logging, chat helpers, permissions, status.
 *
 * The unified layer NEVER replaces the upstream feature switches: cs2feel_* and
 * cs2movement_* keep their names, defaults and fail-closed guards. This layer
 * only adds orchestration (menu / config) on top and can be disabled
 * with cs2u_enable 0 without touching either upstream module.
 */

#if defined _cs2u_core_included
 #endinput
#endif
#define _cs2u_core_included

/* All unified globals are declared in cs2u_shared.sp. */

/* ---- logging / replies --------------------------------------------------- */

void CS2U_Log(const char[] fmt, any ...)
{
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 2);
    LogMessage("%s", buf);
    if (g_cvUDebug != null && GetConVarBool(g_cvUDebug))
        PrintToServer("%s %s", CS2U_PREFIX, buf);
}

void CS2U_ActionLog(const char[] fmt, any ...)
{
    if (g_cvULogActions == null || !GetConVarBool(g_cvULogActions))
        return;
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 2);
    LogMessage("ACTION %s", buf);
}

void CS2U_Reply(int client, const char[] fmt, any ...)
{
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 3);
    if (client > 0 && IsClientInGame(client))
        PrintToChat(client, "%s %s", CS2U_PREFIX, buf);
    else
        PrintToServer("%s %s", CS2U_PREFIX, buf);
}

/* ---- permission / state helpers ------------------------------------------ */

bool CS2U_IsEnabled()
{
    return g_cvUEnable != null && GetConVarBool(g_cvUEnable);
}

/**
 * 1.0.13 -- should the feel layers run for this client?
 *
 * The movement layers have been survivor-gated since 0.4.7 (CS2M_IsSurvivor, with
 * a g_iSkipNotSurvivor counter).  The feel layers (recoil / ballistics / spread)
 * never were: they are driven from OnPlayerRunCmd for whoever the engine calls it
 * for.  A special infected fires no bullets, so the layers can only hurt there --
 * the recoil layer keys on the shared IN_ATTACK bit (claw, pounce and tongue all
 * use it) and the spread layer writes the fired player's weapon object.
 *
 * The gate is deliberately "not infected" instead of "is survivor": survivors,
 * spectators and unassigned clients keep byte-identical behaviour, and only the
 * infected team is skipped.  That keeps "保留原有全部效果" true by construction.
 */
bool CS2U_ShouldRunFeel(int client)
{
    if (g_cvUFeelSurvivorOnly == null || !GetConVarBool(g_cvUFeelSurvivorOnly))
        return true;
    if (client < 1 || client > MaxClients)
        return true;
    if (!IsClientInGame(client))
        return true;
    if (GetClientTeam(client) != CS2U_TEAM_INFECTED)
        return true;

    g_iFeelSkipNotSurvivor++;
    return false;
}

bool CS2U_IsAdmin(int client)
{
    if (client == 0)
        return true;
    if (g_bAuthStrict)
    {
        char source[64];
        return CS2U_AuthResolve(client, source, sizeof(source)) >= CS2U_TIER_ADMIN;
    }
    return CheckCommandAccess(client, "sm_cs2u", ADMFLAG_GENERIC);
}

bool CS2U_IsRoot(int client)
{
    if (client == 0)
        return true;
    if (g_bAuthStrict)
    {
        char source[64];
        return CS2U_AuthResolve(client, source, sizeof(source)) >= CS2U_TIER_ROOT;
    }
    return CheckCommandAccess(client, "sm_cs2u_root", ADMFLAG_ROOT);
}

/* The cvar readers delegate to cs2movement_constants.inc (docs\54 D12): three
 * files had their own copy of the same "missing ConVar reads as zero" rule, so
 * the rule lived in three places and could be changed in one.  The names stay
 * because ~56 call sites use them and a rename would bury this fix. */
int CS2U_CvInt(const char[] name)
{
    return CS2_CvInt(name);
}

float CS2U_CvFloat(const char[] name)
{
    return CS2_CvFloat(name);
}

bool CS2U_CvBool(const char[] name)
{
    return CS2_CvBool(name);
}

/* ---- lifecycle ----------------------------------------------------------- */

void CS2U_OnPluginStart()
{
    g_cvUVersion = CreateConVar("cs2u_version", CS2U_VERSION,
        "CS2Unified merged plugin version.", FCVAR_NOTIFY | FCVAR_DONTRECORD);

    /* A hot reload hands back the PREVIOUS instance's ConVar handle, and
     * CreateConVar does not overwrite the value in that case.  Measured 2026-12-10
     * on the bed: `sm_cvar cs2u_version 9.9.9`, then `sm plugins reload`, and the
     * plugin loads as 1.0.30 while the cvar still reads 9.9.9.  That is worse than
     * cosmetic -- CS2U_PrintStatus prints this string and tests\_cs16_client.ps1
     * refuses to measure when it does not match, so a reloaded server went BLOCKED
     * with "plugin-version-mismatch" and produced no numbers at all.
     * Re-assert the compiled constant so the cvar can never disagree with the smx
     * that just loaded.  One log line records the repair, because a silent fix here
     * would hide the next incarnation of the same problem. */
    char cvVersion[32];
    GetConVarString(g_cvUVersion, cvVersion, sizeof(cvVersion));
    if (!StrEqual(cvVersion, CS2U_VERSION))
    {
        SetConVarString(g_cvUVersion, CS2U_VERSION);
        LogMessage("VERSION-CONVAR-SYNC was=%s now=%s (reload reuse)",
                   cvVersion, CS2U_VERSION);
    }
    g_cvUEnable = CreateConVar("cs2u_enable", "1",
        "Master switch for the unified management layer (menu/config). The upstream feel/movement layers keep their own switches.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvUDebug = CreateConVar("cs2u_debug", "0",
        "Verbose unified-layer logging (0/1).", FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvUMenuChatAlias = CreateConVar("cs2u_menu_chat_alias", "0",
        "0 = only !cs2u is the chat entry (recommended; SourceMod maps !cs2u to sm_cs2u). 1 = also intercept !menu / !c2u for servers where those names are free.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvULogActions = CreateConVar("cs2u_log_actions", "1",
        "1 = write every menu/config action to the SourceMod log.", FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvUBmode = CreateConVar("cs2u_bmode", "0",
        "Trajectory mode: 0 = auto (policy over connected clients), 1 = single (server split, needs the client aim-sync for truthful decals), 2 = multi (matched server), 3 = single climb (server view 0.30 + bullet back to 1.00 so the holes climb above a static crosshair). Persisted in the unified config.",
        FCVAR_NOTIFY, true, 0.0, true, 3.0);
    /* 1.0.52 (docs\70): the one number the client module needs.  REPLICATED so
     * every client sees the server's value without an ini; written by the
     * camera/bullet knob (CS2U_PublishAimRatio) and at map start.  0 = matched,
     * -0.15555 = the CS2 position. */
    g_cvUAimRatio = CreateConVar("cs2u_aim_ratio", "0.000000",
        "Split ratio published to the client module: bullet punch = punch * (1 + ratio). Written by the camera/bullet row; do not set by hand.",
        FCVAR_NOTIFY | FCVAR_REPLICATED, true, -1.0, true, 3.0);
    /* docs\72 §六 / 2026-12-12: the ONE thing a listen-server host cannot get from the
     * server side.  Its jump function is not post-hookable (DHooks cannot find the return
     * address on that build), so the impulse the cs16 model asks for is published here and
     * the client module patches the engine's jump-HEIGHT constant instead:
     *   velocity = sqrt(2 * 800 * height)  ->  height = v^2 / 1600
     * 0 = do not touch (the module restores the stock 57.0 = 302 u/s).  Written by
     * CS2U_PublishJumpHeight() when the movement source is cs1.6; ignored by dedicated
     * servers, where the post-hook already does the job. */
    g_cvUJumpHeight = CreateConVar("cs2u_jump_height", "0.0",
        "Jump height (L4D2 units) published to the client module for a listen-server host: the module rewrites the engine's jump-height constant so the impulse matches cs1.6. 0 = leave the engine alone. Written by the movement source; do not set by hand.",
        FCVAR_NOTIFY | FCVAR_REPLICATED, true, 0.0, true, 400.0);
    g_cvUSimpleMode = CreateConVar("cs2u_simple_mode", "0",
        "0 = the advanced parameter tree (there is no easy/preset view any more, docs\56 phase 2b-2). Kept so a config that stores it still reads.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* 1.0.13: the feel layers are a survivor feature.  1 = do not run recoil /
     * ballistics / spread on the infected team (only the infected are skipped;
     * survivors and spectators are untouched).  0 = the pre-1.0.13 behaviour. */
    g_cvUFeelSurvivorOnly = CreateConVar("cs2u_feel_survivor_only", "1",
        "1 = run the feel layers (recoil / ballistics / spread) for everyone except special infected. 0 = legacy behaviour (no team gate).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* 1.0.45 (docs\56): the server-wide movement source -- the ONE switch the root
     * page's first row drives. It is written first and then fanned out onto the
     * two per-package enables by CS2U_ApplyMovementSource(), so "cs2 / cs1.6 /
     * vanilla" can never end up half-applied. Managed like every other cvar, which
     * is also what makes "point at one and it stays" true: the value rides the
     * persisted table, there is no separate save step. */
    g_cvUMovementSource = CreateConVar("cs2u_movement_source", "1",
        "Server-wide movement source: 0 = vanilla engine movement (both models off), 1 = cs2 model, 2 = CS 1.6 model (also forces cs16movement_default_model 2). Persisted in the unified config.",
        FCVAR_NOTIFY, true, 0.0, true, 2.0);

    CS2U_VisualInit();
    CS2U_ParamsInit();
    /* After movement's CS2M_OnPluginStart (dispatched before this one), so the
     * weapon table is already loaded and the page shows real values. */
    CS2U_WeaponInit();
    /* 1.0.45 (docs\56 phase 2b-2): no CS2U_ModesInit() -- there is no preset table
     * to build.  ConfigInit reads the one persisted table that still exists. */
    CS2U_ConfigInit();
    /* After ConfigInit: the env section must already be parsed before the
     * stored tick profile is re-asserted. */
    CS2U_EnvInit();

    char menuMsg[192];
    CS2U_MenuCfgLoad(true, menuMsg, sizeof(menuMsg));

    CS2U_MenuInit();

    RegConsoleCmd("sm_cs2u", Cmd_Menu, "Open the CS2Unified admin menu (ADMFLAG_GENERIC).");
    RegConsoleCmd("sm_cs2u_menu", Cmd_Menu, "Alias of sm_cs2u.");

    RegAdminCmd("sm_cs2u_status", Cmd_Status, ADMFLAG_GENERIC,
        "Print the unified feel/movement/config status.");
    /* P1-2 acceptance instrument (docs\45 section 2.5).  CS2UE_MoveSetSpeedLicence has
     * no command surface -- only the cs1.6 layer calls it -- so a measurement that
     * needs two clients with DIFFERENT ceilings had no way to build its fixture. That
     * matters because with every client on the same target, "wrote the wrong player"
     * and "wrote the right player" look identical in the per-slot diagnostic. This
     * sets the in-memory licence; it is still only consumed when
     * cs2movement_speed_licence is 1, so it cannot change a normal server. */
    RegAdminCmd("sm_cs2u_licence", Cmd_Licence, ADMFLAG_GENERIC,
        "Usage: sm_cs2u_licence <target> <speed> [duckSpeed]  -- set a per-player speed licence (needs cs2movement_speed_licence 1).");
    /* Kept registered as a refusal-with-directions (docs\56 phase 2b-2); the
     * description says so instead of promising a list that no longer exists. */
    RegAdminCmd("sm_cs2u_presets", Cmd_ListPresets, ADMFLAG_GENERIC,
        "Presets were removed; prints where the settings live now.");
    RegAdminCmd("sm_cs2u_set", Cmd_Set, ADMFLAG_GENERIC,
        "Usage: sm_cs2u_set <cvar> <value>  -- change one managed parameter with validation (ROOT-only parameters are still gated per item).");
    RegAdminCmd("sm_cs2u_split", Cmd_Split, ADMFLAG_ROOT,
        "Usage: sm_cs2u_split <camera 0.3-1.6> [pattern 0.5-5.0] -- sets the view (camera) and bullet pattern amplitudes (default pattern 4.1993 = CS2 peak ratio on camera 1.600). Publishes cs2u_aim_ratio.");
    RegAdminCmd("sm_cs2u_preset", Cmd_Preset, ADMFLAG_ROOT,
        "Presets were removed; prints what to use instead.");
    RegAdminCmd("sm_cs2u_save", Cmd_Save, ADMFLAG_ROOT,
        "Usage: sm_cs2u_save  -- write the current 53 values into the config's settings table.");
    RegAdminCmd("sm_cs2u_reload", Cmd_Reload, ADMFLAG_ROOT,
        "Reload configs/cs2unified/cs2unified.cfg (previous tables are kept on failure).");
    RegAdminCmd("sm_cs2u_rollback", Cmd_Rollback, ADMFLAG_ROOT,
        "Restore the 53 values captured before the last parameter change.");
    RegAdminCmd("sm_cs2u_diag", Cmd_Diag, ADMFLAG_ROOT,
        "Run the unified diagnostics (gamedata, signatures, module status).");
    RegAdminCmd("sm_cs2u_menuruler", Cmd_MenuRuler, ADMFLAG_ROOT,
                "Open one of three row-budget rulers (0 = 9 rows, 1 = 7 rows + pager, 2 = today's 2-line title). Screenshot the panel: the last fully drawn row number is the budget.");
    RegAdminCmd("sm_cs2u_menudump", Cmd_MenuDump, ADMFLAG_ROOT,
        "Dump the eight menu pages to the server console (no client needed; static acceptance).");
}

/* docs\56 section 3: the three-state source, written onto the two package
 * enables.  Note what cs1.6 does NOT do: it keeps cs2movement_enable at 1,
 * because cs16 rebuilds its movement basis ON the cs2 layer (docs\51 section 5.7),
 * and "exactly one writer per tick" is decided by CS16_ShouldTakeOver rather than
 * by the enables (verify pins that with the "exactly one movement writer" gate).
 * A package that is not installed makes FindConVar return null; the assignment is
 * skipped and the source still records what the operator asked for, which is what
 * the layer table then reports as dep-missing. */
/* 1.0.46 (docs\65 §9): the default model is a MANAGED parameter, so the source has to
 * write it through the persisted table.  A bare SetConVarInt here was silently undone
 * 0.5 s later: OnConfigsExecuted applies the source immediately and only THEN schedules
 * Timer_UApplyPersisted, which re-applies every managed setting from the file -- so the
 * file's stale "default_model" won and `source=2` ended up with `default=cs2`
 * (measured 2026-12-12 14:18 after a reload).  That is the exact drift this change
 * exists to remove, so the write goes through the same door as every other knob. */
void CS2U_SourceSetModel(int want)
{
    ConVar model = FindConVar("cs16movement_default_model");
    if (model == null)
    {
        CS2U_Log("SOURCE-MODEL skip want=%d (ConVar not registered)", want);
        return;
    }

    int cur = GetConVarInt(model);
    if (cur == want)
        return;                       /* already right: do not churn the file */

    /* 1.0.46 (docs\65 §9): a plain ConVar write is enough now that the model is not a
     * managed parameter: nothing else can set it, and every load path replays the source
     * AFTER the settings table lands (CS2U_ScheduleStartupPersist / Timer_UApplyPersisted),
     * so the runtime value is re-derived instead of being restored from the file. */
    SetConVarInt(model, want);
    CS2U_Log("SOURCE-MODEL %d -> %d (derived from cs2u_movement_source)", cur, want);
}

void CS2U_ApplyMovementSource(int source)
{
    ConVar mv = FindConVar("cs2movement_enable");
    ConVar cs16 = FindConVar("cs16movement_enable");

    /* 1.0.46 (docs\65 §9): the source writes the GLOBAL DEFAULT MODEL too, not just the
     * two enables.  Before this, switching to cs2 left default_model at 2 (cs16), so
     * every fresh join carried a cs16 intent that the enable then had to veto -- one
     * CS16-MODEL-DEGRADED line per connection, and a "which model am I on?" question the
     * menu could not answer.  The three states map 1:1 onto the model enum:
     *   0 vanilla  -> 0 baseline
     *   1 cs2      -> 1 cs2
     *   2 cs1.6    -> 2 cs1.6
     * With the per-player table retired (same docs page) this makes "what the server
     * runs" and "what a player gets" the same number. */
    if (source == 2)
    {
        if (mv != null)    SetConVarInt(mv, 1);
        if (cs16 != null)  SetConVarInt(cs16, 1);
        CS2U_SourceSetModel(2);
    }
    else if (source == 1)
    {
        if (mv != null)    SetConVarInt(mv, 1);
        if (cs16 != null)  SetConVarInt(cs16, 0);
        CS2U_SourceSetModel(1);
    }
    else
    {
        if (mv != null)    SetConVarInt(mv, 0);
        if (cs16 != null)  SetConVarInt(cs16, 0);
        CS2U_SourceSetModel(0);
    }

    CS2U_PublishJumpHeight(source);
}

/* docs\72 §六: keep the client module's jump-height patch in step with the source.
 *
 * Only cs1.6 asks for a different impulse (the engine's 302 u/s is the CS2/HL2 one); the
 * cs16 layer's own post-hook delivers it on a dedicated server, and on a listen host the
 * module rewrites the constant instead.  Height = v^2 / (2g) with g = 800, i.e.
 * 268.328 -> 45.00, 262.07 -> 42.93. */
void CS2U_PublishJumpHeight(int source)
{
    if (g_cvUJumpHeight == null)
        return;

    if (source != 2)
    {
        SetConVarFloat(g_cvUJumpHeight, 0.0);
        return;
    }

    float v = 268.328156;
    ConVar impulse = FindConVar("cs16movement_jump_impulse");
    if (impulse != null)
        v = GetConVarFloat(impulse);

    float height = (v * v) / 1600.0;
    if (height < 1.0 || height > 400.0)
        height = 45.0;                      /* the documented cs1.6 value */

    SetConVarFloat(g_cvUJumpHeight, height);
    CS2U_Log("JUMPH-PUBLISH source=%d impulse=%.3f height=%.2f", source, v, height);
}

void CS2U_OnConfigsExecuted()
{
    CS2U_Log("CONEXEC-ENTER params=%d enabled=%d", g_iParamCount, CS2U_IsEnabled() ? 1 : 0);

    /* Normal (non-hibernating) path: the map's configs execute at/after this
     * callback, so persisted settings must land last -- defer by a short timer
     * and re-assert the movement global layer afterwards.  This callback only
     * fires when the server is simulating; on an empty server it never runs at
     * all (docs/06 L34), which is why CS2U_ScheduleStartupPersist() exists.
     *
     * The handle is deliberately not stored: TIMER_FLAG_NO_MAPCHANGE closes the
     * timer on a map change, and a retained handle would then be stale. Plugin
     * unload closes any pending plugin timer automatically. */
    CreateTimer(0.50, Timer_UApplyPersisted, _, TIMER_FLAG_NO_MAPCHANGE);

    /* 1.0.45 (docs\56): re-assert the source after every map, because the map's
     * cfgs can rewrite cs2movement_enable / cs16movement_enable behind our back.
     * The stored value is authoritative; the enables are derived from it. */
    CS2U_ApplyMovementSource(g_cvUMovementSource != null ? GetConVarInt(g_cvUMovementSource) : 1);
}

/* Boot-time apply (1.0.24; re-scoped in 1.0.25).
 *
 * This is the ONLY apply that is guaranteed to run on a freshly started server.
 * The 1.0.24 note here blamed the late-load rule; the real cause is measured in
 * docs/06 L34 / docs/28: an L4D2 server with no human client is hibernating, so
 * the engine does not advance a game frame, and SourceMod pumps OnGameFrame,
 * OnConfigsExecuted and every CreateTimer from that same frame loop.  All three
 * are dead until the first player connects -- "sm_c2m_tick" reports a frozen
 * tickcount while console/RCON commands keep working.
 *
 * 1.0.24 stopped there, so the value applied here was overwritten a moment
 * later: cs2movement.cfg (an AutoExecConfig of the merged movement module) is
 * executed during level init, i.e. AFTER this call, and it carries the shipped
 * `cs2movement_air_jump_speed 0` / `cs2movement_lowspeed_sustain 0`.  The 0.5 s
 * timer above is what used to undo that, and it cannot run on an empty server.
 * 1.0.25 removes the clobber at its source instead (patches/movement_l34 drops
 * the AutoExecConfig registration), so this call is the last writer and needs no
 * frame.  Verified with a frozen tickcount: boot with zero commands leaves
 * air_jump=1, sustain=1.
 *
 * Applying here is idempotent with the timer path below; the table is the same
 * and "applied once per map" is tracked by g_fUPersistAt. */
void CS2U_ScheduleStartupPersist()
{
    int applied = CS2U_ApplyPersistedSettings();
    if (applied > 0)
    {
        CS2U_ReconcileMovement();
        CS2U_Log("PERSIST-STARTUP params=%d (boot apply, no frame needed)", applied);
    }

    /* 1.0.46 (docs\65 §9): this is the path `sm plugins reload` takes (no map change,
     * so OnConfigsExecuted never fires here).  The file's cs16movement_default_model
     * therefore lands last and wins over the source, which is backwards -- the source is
     * the policy, the file is storage.  Replay the source right after the table lands.
     * Measured before this line: reload kept `source=2` but reported `default=cs2`. */
    CS2U_ApplyMovementSource(g_cvUMovementSource != null ? GetConVarInt(g_cvUMovementSource) : 1);
}

/* Deferred re-apply, driven from OnGameFrame.
 *
 * The deadline is in game time, which only advances once the server is actually
 * simulating.  That is the point: this is the net that catches "something
 * rewrote a managed ConVar while the map was live", and it becomes active at the
 * exact moment the engine wakes up -- i.e. when the first player connects to a
 * hibernating server.  It is NOT the boot path; the boot path is
 * CS2U_ScheduleStartupPersist(), which needs no frame at all.
 *
 * (1.0.24 wrote here that "timers never fire but OnGameFrame does".  Both are
 * pumped by the same frame loop, so both were simply asleep: docs/06 L34.) */
float g_fUPersistAt = 0.0;

void CS2U_ScheduleStartupPersistDeferred()
{
    g_fUPersistAt = GetGameTime() + 1.5;
}

void CS2U_TickPersistApply()
{
    if (g_fUPersistAt <= 0.0)
        return;
    if (GetGameTime() < g_fUPersistAt)
        return;
    g_fUPersistAt = 0.0;

    int applied = CS2U_ApplyPersistedSettings();
    if (applied > 0)
    {
        CS2U_ReconcileMovement();
        CS2U_Log("PERSIST-DEFERRED params=%d (after the map configs)", applied);
    }
}

public Action Timer_UApplyPersisted(Handle timer)
{
    if (!CS2U_IsEnabled())
        return Plugin_Stop;

    int applied = CS2U_ApplyPersistedSettings();
    if (applied > 0)
    {
        CS2U_ReconcileMovement();
        /* The persisted table is what turns crouch_slide back on after a map
         * change, so this is the moment an admin would otherwise see slide=1
         * with no slide and no explanation.  The movement helper is latched. */
        CS2UE_MoveCheckSlideReadiness("persist-apply");
        CS2U_Log("PERSIST-APPLY params=%d", applied);
    }

    /* The tick adaptation lives outside the 39 settings, so it needs its own
     * re-assert here (and only here: an unadapted server logs nothing). */
    CS2U_EnvApplyStored();

    /* 1.0.46 (docs\65 §9): the movement source is a POLICY and the settings table is
     * just storage, so the source has to win -- and it has to win LAST.  OnConfigsExecuted
     * applies it immediately and then schedules this timer, which wrote back whatever the
     * file held for cs16movement_default_model: `source=2` came back as `default=cs2`
     * after a reload (measured 2026-12-12 14:18/14:19).  Re-asserting here makes the
     * order "file lands, then the source overrides" true on both paths -- map change and
     * `sm plugins reload`. */
    CS2U_ApplyMovementSource(g_cvUMovementSource != null ? GetConVarInt(g_cvUMovementSource) : 1);
    return Plugin_Stop;
}

void CS2U_OnPluginEnd()
{
    CS2U_ConfigShutdown();
}

void CS2U_ReconcileMovement()
{
    if (!CS2U_CvBool("cs2movement_enable"))
        return;
    if (!CS2U_CvBool("cs2movement_apply_global"))
        return;
    CS2UE_MoveApplyGlobal();
    CS2UE_MoveReassertGlobal();
}

/* ---- chat aliases -------------------------------------------------------- */

Action CS2U_OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
    if (client <= 0 || !CS2U_IsEnabled())
        return Plugin_Continue;
    if (!StrEqual(command, "say") && !StrEqual(command, "say_team"))
        return Plugin_Continue;

    /* Weapon-speed input mode pre-empts the chat aliases: the admin is typing a
     * number into a menu prompt, so the line must be swallowed (not broadcast)
     * even when cs2u_menu_chat_alias is 0. */
    if (CS2U_WeaponHandleInput(client, sArgs))
        return Plugin_Handled;

    if (g_cvUMenuChatAlias == null || !GetConVarBool(g_cvUMenuChatAlias))
        return Plugin_Continue;

    if (StrEqual(sArgs, "!menu", false) || StrEqual(sArgs, "!c2u", false))
    {
        if (!CS2U_AuthCheck(client, "chat-alias"))
            return Plugin_Handled;
        CS2U_MenuOpen(client);
        return Plugin_Handled;
    }
    return Plugin_Continue;
}

/* ---- console commands ---------------------------------------------------- */

public Action Cmd_Menu(int client, int args)
{
    if (client == 0)
    {
        CS2U_Reply(0, "The menu is client-only. From the server console use sm_cs2u_status / sm_cs2u_set.");
        return Plugin_Handled;
    }
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    if (!CS2U_AuthCheck(client, "command"))
        return Plugin_Handled;
    CS2U_MenuOpen(client);
    return Plugin_Handled;
}

public Action Cmd_Status(int client, int args)
{
    CS2U_PrintStatus(client);
    return Plugin_Handled;
}

/**
 * P1-2 acceptance instrument (docs/45 section 2.5): set a per-player speed licence.
 *
 * Why this exists here and not in the movement module: the licence lives behind
 * CS2UE_MoveSetSpeedLicence, which only the cs1.6 layer calls, so there was no way to
 * build the fixture the acceptance needs -- two clients with DIFFERENT ceilings. With
 * every client on the same target, "the callback resolved the wrong player" and "it
 * resolved the right one" produce identical per-slot readings.
 *
 * It writes the in-memory licence only, and that licence is consumed only while
 * cs2movement_speed_licence is 1, so a normal server is unaffected.
 */
public Action Cmd_Licence(int client, int args)
{
    if (args < 2)
    {
        CS2U_Reply(client, "usage: sm_cs2u_licence <target> <speed> [duckSpeed]  (needs cs2movement_speed_licence 1)");
        return Plugin_Handled;
    }

    char who[64], speedArg[32], duckArg[32];
    GetCmdArg(1, who, sizeof(who));
    GetCmdArg(2, speedArg, sizeof(speedArg));

    /* Resolve "#userid" from the server console directly: FindTarget(0, "#n") answers
     * "No matching client" there, and its ReplyToTargetError needs a translation
     * phrase this build does not ship, so the failure surfaced as an exception.
     * Bots are allowed on purpose -- they are half of the fixture. */
    int target = 0;
    if (who[0] == '#')
    {
        /* A "#userid" that is no longer connected must NOT fall through to FindTarget:
         * it answers via ReplyToTargetError, whose translation phrase this build does
         * not ship, so the miss surfaced as an exception. Closing the last fixture left
         * the bed with a stale id and reproduced exactly that. */
        int uid = StringToInt(who[1]);
        target = GetClientOfUserId(uid);
        if (target <= 0)
        {
            CS2U_Reply(client, "LICENCE-FAIL userid %d is not connected ('#uid' means exactly that client; use a name to search)", uid);
            return Plugin_Handled;
        }
    }
    else
    {
        target = FindTarget(client, who, true, true);
    }

    if (target <= 0)
    {
        CS2U_Reply(client, "LICENCE-FAIL no target matched '%s'", who);
        return Plugin_Handled;
    }

    float speed = StringToFloat(speedArg);
    if (speed < 0.0)
        speed = 0.0;
    float duckSpeed = -1.0;
    if (args >= 3 && GetCmdArg(3, duckArg, sizeof(duckArg)))
        duckSpeed = StringToFloat(duckArg);

    CS2UE_MoveSetSpeedLicence(target, speed, duckSpeed);
    CS2U_Reply(client, "LICENCE slot=%d speed=%.1f duck=%.1f consumed=%d",
               target, speed, duckSpeed, CS2UE_MoveLicenceEnabled() ? 1 : 0);
    LogMessage("LICENCE-SET slot=%d speed=%.1f duck=%.1f consumed=%d",
               target, speed, duckSpeed, CS2UE_MoveLicenceEnabled() ? 1 : 0);
    return Plugin_Handled;
}

/* docs\56 phase 2b-2: the container is gone, so this command can no longer list
 * anything.  It stays REGISTERED for the same reason sm_cs2u_preset does -- an old
 * console line or cfg must get an explanation instead of "unknown command" -- and
 * it names where the settings actually live now. */
public Action Cmd_ListPresets(int client, int args)
{
    CS2U_Reply(client, "预设已移除 / presets removed：只保留一套默认标准设置。");
    CS2U_Reply(client, "调参：菜单「手感 / 移动与受伤 / cs1.6」，或 sm_cs2u_set <cvar> <value>；保存：sm_cs2u_save；回看：sm_cs2u_status。");
    return Plugin_Handled;
}

/* 1.0.53 experiment surface: CS2 keeps the bullet pattern fixed and lets the
 * view follow only part of it (view punch vs aim punch).  This command exposes
 * exactly that one degree of freedom on our side:
 *
 *   pattern (bullets) defaults to CS2U_CS2_BULLET = 4.1993 (camera 1.600 x
 *       2.624533, docs\82) and can be dialled 0.5-5.0
 *   camera = <scale>, and ballistics_scale = pattern/camera - 1
 *
 * The client ratio is published with it, so the client module follows without
 * a rebuild. */
public Action Cmd_Split(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    if (args < 1)
    {
        CS2U_Reply(client, "Usage: sm_cs2u_split <camera 0.3-1.6> [pattern 0.5-5.0]");
        CS2U_Reply(client, "  camera  = 相机跟随多少（1.600 配 4.1993 即 CS2 档；越低弹道离准星越远）");
        CS2U_Reply(client, "  pattern = 弹道抬升总量（表值倍率；不填沿用当前 %.3f）", CS2U_PatternScale());
        return Plugin_Handled;
    }

    char arg[16];
    GetCmdArg(1, arg, sizeof(arg));
    float cam = StringToFloat(arg);
    if (!(cam >= 0.30 && cam <= 1.60))
    {
        CS2U_Reply(client, "Rejected: camera must be 0.30-1.60 (got %s)", arg);
        return Plugin_Handled;
    }

    /* Second argument is the pattern magnitude.  The old "table = 4.995 deg,
     * delivery = 0.867/0.930" pair came from one a45 run and cannot carry the
     * absolute calibration (measured 2026-12-12: every split level felt too
     * small in game).  Making it an argument turns that guess into a dial. */
    float pattern = CS2U_PatternScale();
    if (args >= 2)
    {
        char arg2[16];
        GetCmdArg(2, arg2, sizeof(arg2));
        float p = StringToFloat(arg2);
        if (!(p >= 0.50 && p <= 5.0))
        {
            CS2U_Reply(client, "Rejected: pattern must be 0.50-5.00 (got %s)", arg2);
            return Plugin_Handled;
        }
        pattern = p;
        CS2U_SetPatternScale(p);
    }
    float ratio = (pattern / cam) - 1.0;
    char viewS[16], ballS[16], err[128];

    Format(viewS, sizeof(viewS), "%.3f", cam);
    /* SourceMod Format truncates float digits (4.1993f -> "4.1992" at %.4f), so add
     * half a unit in the last place to round; %.4f then keeps 4.1993/1.6-1 = 1.6246. */
    float ratioOut = ratio + (ratio >= 0.0 ? 0.00005 : -0.00005);
    Format(ballS, sizeof(ballS), "%.4f", ratioOut);  /* recoil_scale stays 1.0 */

    if (!CS2U_ParamSetValue("cs2feel_enable", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_mode", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_scale", "1.000", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_view_scale", viewS, err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_mode", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_scale", ballS, err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_yaw", "1", err, sizeof(err)))
    {
        CS2U_Reply(client, "Rejected: %s", err);
        return Plugin_Handled;
    }
    CS2U_PublishAimRatio();
    float patternOut = pattern + 0.00005;
    CS2U_Reply(client, "split: camera %.3f / pattern %.4f（ratio %s%.4f）— 相机跟随越低，弹孔离准星越远",
               cam, patternOut, ratio < 0 ? "-" : "+", FloatAbs(ratioOut));
    CS2U_Reply(client, "弹道交付约 %.2f°（表值倍率 %.3f；CS2 档 = sm_cs2u_split 1.60 4.1993）",
               pattern * CS2U_TableDegrees(), pattern);
    CS2U_ActionLog("cmd-split camera=%.3f pattern=%.4f ratio=%.4f by=%d", cam, patternOut, ratioOut, client);
    return Plugin_Handled;
}

public Action Cmd_Set(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    if (args < 2)
    {
        CS2U_Reply(client, "Usage: sm_cs2u_set <cvar> <value>");
        return Plugin_Handled;
    }
    char cvar[64], value[32], err[192];
    GetCmdArg(1, cvar, sizeof(cvar));
    GetCmdArg(2, value, sizeof(value));

    int idx = CS2U_ParamFind(cvar);
    if (idx < 0)
    {
        /* 1.0.46 (docs\65 §7): the two movement master switches stopped being managed
         * parameters -- the movement source writes them.  Answering them with "unknown
         * parameter" would point the operator at the wrong place, and answering them
         * by writing the cvar directly would recreate the second writer this change
         * removed.  Name the ONE switch instead. */
        if (StrEqual(cvar, "cs2movement_enable", false)
         || StrEqual(cvar, "cs16movement_enable", false)
         || StrEqual(cvar, "cs16movement_default_model", false))
        {
            CS2U_Reply(client, "'%s' 由「移动源」管理 / owned by cs2u_movement_source（0 原版 / 1 cs2 / 2 cs1.6）：sm_cs2u_set cs2u_movement_source <0-2>", cvar);
            return Plugin_Handled;
        }
        CS2U_Reply(client, "Unknown managed parameter '%s'. Use sm_cs2u_status for the list.", cvar);
        return Plugin_Handled;
    }
    if (!CS2U_ParamCanEdit(client, idx))
    {
        CS2U_Reply(client, "Access denied: '%s' requires %s.", cvar,
                   g_iParamAccess[idx] == PARAM_ACCESS_ROOT ? "ADMFLAG_ROOT" : "ADMFLAG_GENERIC");
        return Plugin_Handled;
    }
    if (!CS2U_ParamSet(idx, value, err, sizeof(err)))
    {
        CS2U_Reply(client, "Rejected: %s", err);
        return Plugin_Handled;
    }
    char persistMsg[256];
    if (CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
        CS2U_Reply(client, "OK: %s = %s (persisted)", cvar, value);
    else
        CS2U_Reply(client, "OK: %s = %s, but persistence failed: %s", cvar, value, persistMsg);

    /* cs2u_bmode is a policy value, not just a cvar: the seven structure cvars
     * must move with it.  The menu row did this, the console command did not,
     * which made `sm_cs2u_set cs2u_bmode 3` silently do nothing visible. */
    if (StrEqual(cvar, "cs2u_bmode", false))
    {
        int u = 0;
        int eff = CS2U_BmodeEffective(u);
        char bmsg[192];
        if (CS2U_BmodeApply(eff, bmsg, sizeof(bmsg)))
            CS2U_Reply(client, "结构：%s", bmsg);
        else
            CS2U_Reply(client, "结构应用失败：%s", bmsg);
    }

    /* 1.0.45: the movement source is a POLICY value too, and this is the same gap
     * cs2u_bmode had: the menu row called CS2U_ApplyMovementSource(), the console
     * command did not, so `sm_cs2u_set cs2u_movement_source 2` stored "cs1.6" and
     * left both enables untouched until the next map -- measured on the bed
     * 2026-12-11 23:26 (source=2 persisted, cs16movement_enable still 0). */
    if (StrEqual(cvar, "cs2u_movement_source", false))
    {
        CS2U_ApplyMovementSource(CS2U_CvInt("cs2u_movement_source"));
        CS2U_Reply(client, "移动源已应用 / source applied（两包 enable 已按三态表写入）");
    }

    CS2U_ActionLog("set cvar=%s value=%s by=%d", cvar, value, client);
    CS2U_ReconcileMovement();
    return Plugin_Handled;
}

public Action Cmd_Preset(int client, int args)
{
    /* docs\56 phase 2: presets are gone -- "default standards only". The command
     * stays REGISTERED so an old console line or cfg gets an explanation instead of
     * "unknown command", but it cannot write the 39-value batch any more. Applying
     * one is now a deliberate act through the movement source or the parameter rows.
     * (sm_cs2u_presets got the same treatment in 1.0.45: it now answers with
     * directions instead of names, because the container it listed is gone.) */
    CS2U_Reply(client, "预设已移除 / presets removed：请用「移动源 / Movement source」三选一（cs2 / cs1.6 / 原版），或逐项调参");
    return Plugin_Handled;
}

public Action Cmd_Save(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    /* 1.0.45: a name argument is no longer a preset target. Say so once, then do
     * the only thing save does -- write the 53 live values into `settings`. */
    if (args >= 1)
        CS2U_Reply(client, "注意：%s 不会被存成预设（预设已移除，docs\\56 phase 2b-2）；本次只保存当前 53 项设置。", "参数名");

    char msg[256];
    if (CS2U_ConfigSave(client, msg, sizeof(msg)))
        CS2U_Reply(client, "%s", msg);
    else
        CS2U_Reply(client, "Save failed: %s", msg);
    return Plugin_Handled;
}

public Action Cmd_Reload(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    char msg[256], menuMsg[192];
    bool okCfg = CS2U_ConfigReload(msg, sizeof(msg));
    bool okMenu = CS2U_MenuCfgReload(menuMsg, sizeof(menuMsg));
    CS2U_Reply(client, "%s %s", okCfg ? "OK:" : "Reload failed:", msg);
    CS2U_Reply(client, "%s %s", okMenu ? "OK:" : "Menu config failed:", menuMsg);
    return Plugin_Handled;
}

public Action Cmd_Rollback(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    char msg[256];
    if (CS2U_Rollback(msg, sizeof(msg)))
        CS2U_Reply(client, "%s", msg);
    else
        CS2U_Reply(client, "Rollback failed: %s", msg);
    return Plugin_Handled;
}

public Action Cmd_Diag(int client, int args)
{    CS2U_PrintStatus(client);

    /* Slide gate breakdown: the status line says ready=0, this says which gate
     * is the one blocking it (all of them are ANDed in
     * CS2M_MoveDuckSpeedEnabled). */
    CS2U_Reply(client, "slide gates: hook=%d enable=%d duck_speed=%d weapon_speed_mode=%d write_props=%d speed_enforce=%d (all required)",
               CS2UE_CheckParamsReady() ? 1 : 0,
               CS2U_CvInt("cs2movement_enable"),
               CS2U_CvInt("cs2movement_duck_speed"),
               CS2U_CvInt("cs2movement_weapon_speed_mode"),
               CS2U_CvInt("cs2movement_write_props"),
               CS2U_CvInt("cs2movement_speed_enforce"));

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), "gamedata/l4d2_cs2feel.txt");
    CS2U_Reply(client, "gamedata l4d2_cs2feel.txt: %s", FileExists(path) ? "present" : "MISSING");
    BuildPath(Path_SM, path, sizeof(path), "gamedata/cs2movement.txt");
    CS2U_Reply(client, "gamedata cs2movement.txt: %s", FileExists(path) ? "present" : "MISSING");
    CS2U_ConfigPath(path, sizeof(path));
    CS2U_Reply(client, "config: %s", path);
    CS2U_Reply(client, "feel config: weapons=%d mapped=%d native=%d",
               CS2FE_WeaponCount(), CS2FE_MappedCount(), CS2FE_NativeCount());
    if (!CS2FE_SignaturesValid())
    {
        char sigErr[192];
        CS2FE_SigError(sigErr, sizeof(sigErr));
        CS2U_Reply(client, "feel signature error: %s", sigErr);
    }
    return Plugin_Handled;
}

public Action Cmd_MenuRuler(int client, int args)
{
    int shape = 0;
    if (args >= 1)
        shape = GetCmdArgInt(1);
    if (shape < 0 || shape > 2)
        shape = 0;

    /* Console/RCON has no screen, so the row budget can only be measured on a real
     * client.  ROOT may name one (`sm_cs2u_menuruler 0 #2`) -- otherwise the reply
     * says plainly that nothing was displayed instead of claiming success. */
    int target = client;
    if (args >= 2)
    {
        if (!CheckCommandAccess(client, "sm_cs2u_menuruler_other", ADMFLAG_ROOT))
        {
            CS2U_Reply(client, "指名目标需要 ROOT / naming a target needs ROOT");
            return Plugin_Handled;
        }
        char arg[16];
        GetCmdArg(2, arg, sizeof(arg));
        char idbuf[16];
        strcopy(idbuf, sizeof(idbuf), arg);
        if (idbuf[0] == '#')
            target = GetClientOfUserId(StringToInt(idbuf[1]));
        else
            target = StringToInt(arg);
    }

    int kind = GetCmdArgInt(1);
    if (args >= 2 && kind < 0) kind = shape;
    if (shape < 0 || shape > 2)
        shape = 0;

    if (target <= 0 || !IsClientInGame(target))
    {
        CS2U_Reply(client, "ruler %d / 3 NOT shown -- no client (控制台没有屏幕，用 `sm_cs2u_menuruler %d #<userid>`)",
                   shape + 1, shape);
        return Plugin_Handled;
    }
    CS2U_MenuRuler(target, shape);
    CS2U_Reply(client, "ruler %d / 3 opened for client %d -- the last FULL row number is the budget",
               shape + 1, target);
    return Plugin_Handled;
}

public Action Cmd_MenuDump(int client, int args)
{
    CS2U_MenuDumpAll();
    CS2U_Reply(client, "menu dump: 8 contexts written to the server console");
    return Plugin_Handled;
}

/* ---- status -------------------------------------------------------------- */

void CS2U_PrintStatus(int client)
{
    char version[32];
    GetConVarString(g_cvUVersion, version, sizeof(version));
    CS2U_Reply(client, "== CS2Unified %s ==", version);

    /* 1.0.37: the layer table leads, and it leads for a reason.  Every line below
     * describes one layer's internals, so a reader who does not yet know WHICH
     * layers are up reads them as noise -- worse, "movement: ... enable=0" scrolls
     * past as a switch when the switch is not the cause.  Refreshing here (rather
     * than caching at load) costs a handful of ConVar reads and means the block is
     * true at the moment it is asked, including after an operator flips a cvar.
     * One source of truth: src\cs2u_layers.sp. */
    char layerBuf[192];
    CS2U_LayersRefresh();
    CS2U_LayersHead(layerBuf, sizeof(layerBuf));
    CS2U_Reply(client, "%s", layerBuf);
    for (int i = 0; i < CS2U_LAYER_COUNT; i++)
    {
        CS2U_LayersLine(i, layerBuf, sizeof(layerBuf));
        CS2U_Reply(client, "%s", layerBuf);
    }

    CS2U_Reply(client, "management: enable=%d config=%s managed_params=%d",
               CS2U_CvInt("cs2u_enable"),
               g_bUConfigLoaded ? "loaded" : "not-loaded",
               CS2U_ParamCount());
    if (g_sUConfigError[0] != '\0')
        CS2U_Reply(client, "config error: %s", g_sUConfigError);
    CS2U_Reply(client, "menu: layout=%s advanced_default=%d auth=%s steamids=%d groups=%d",
               g_bMenuCfgLoaded ? "loaded" : "fallback",
               g_bMenuAdvancedDefault ? 1 : 0,
               g_bAuthStrict ? "strict" : "flag",
               g_iAuthSteamCount, g_iAuthGroupCount);
    if (g_sMenuCfgError[0] != '\0')
        CS2U_Reply(client, "menu config error: %s", g_sMenuCfgError);
    CS2U_Reply(client, "feel: active=%d sig_ready=%d offset=%d weapons=%d mapped=%d",
               CS2FE_IsActive() ? 1 : 0, CS2FE_SignaturesValid() ? 1 : 0, CS2FE_SigOffset(),
               CS2FE_WeaponCount(), CS2FE_MappedCount());
    CS2U_Reply(client, "feel: recoil_mode=%d scale=%.3f view=%.3f ballistics_mode=%d scale=%.3f yaw=%d spread_mode=%d",
               CS2U_CvInt("cs2feel_recoil_mode"),
               CS2U_CvFloat("cs2feel_recoil_scale"),
               CS2U_CvFloat("cs2feel_recoil_view_scale"),
               CS2U_CvInt("cs2feel_ballistics_mode"),
               CS2U_CvFloat("cs2feel_ballistics_scale"),
               CS2U_CvInt("cs2feel_ballistics_yaw"),
               CS2U_CvInt("cs2feel_spread_mode"));
    /* Stage D: the feel block above reads ConVars and link answers, which stay
     * meaningful with the package absent; the sentence that explains WHY is the
     * layer's own, and it is written only when the link cannot print it. */
    if (!CS2FE_PrintStatus(client))
        CS2U_Reply(client, "feel: package not loaded (cs2feel.smx missing; layer table says dep-missing)");
    /* 1.0.13: team scope.  feel_survivor_only=1 is the shipped policy (the
     * infected team is skipped in OnPlayerRunCmd); the two counters are the
     * evidence that the gates are actually firing at runtime. */
    CS2U_Reply(client, "team gate: feel_survivor_only=%d feel_skipped_infected=%d movement_skipped_non_survivor=%d",
               CS2U_CvInt("cs2u_feel_survivor_only"), g_iFeelSkipNotSurvivor, CS2UE_MoveSkipNotSurvivor());
    /* Batch 4 (docs\53 section 7.10): the movement block is printed by the layer
     * that owns those counters. Formatting it here meant this file read twelve
     * movement globals across the package boundary the split is about to draw. */
    CS2UE_PrintStatus(client);

    CS2U_Reply(client, "visual: tracer=%d simple_mode=%d",
               CS2U_CvInt("cs2u_tracer_enable"),
               CS2U_CvInt("cs2u_simple_mode"));

    /* Tick environment: the measured rate is the only trustworthy input, and
     * the stored adaptation is a separate channel from the 39 settings, so it
     * gets its own line (hz / band / what the profile resolves to / stored). */
    CS2U_EnvProbe();
    CS2U_EnvPlanBuild();
    CS2U_Reply(client, "env: hz=%.2f dedicated=%d maxplayers=%d band=%d profile_cvar=%d profile_resolved=%d stored=%d plan=%d",
               g_fEnvHz + 0.0005, g_bEnvDedicated ? 1 : 0, g_iEnvMaxPlayers, g_iEnvBand,
               g_iEnvProfileCvar, g_iEnvProfileResolved,
               g_bEnvPersist ? g_iEnvPersistProfile : -1,
               CS2U_EnvPlanTotal());

    /* CS 1.6 model (step 4): selection state only until the physics lands. */
    /* Same rule as the movement block: the cs1.6 layer owns this sentence. */
    CS2UE_Cs16PrintStatus(client);
}
