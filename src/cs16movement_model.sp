/**
 * cs16movement_model.sp -- model selection, persistence and switching (ADR-2/3).
 *
 * P1 scope: the selection path only.
 *   * configs/cs2unified/models.cfg  (SteamID -> model), soft-fail on damage
 *   * explicit choice per SteamID, otherwise cs16movement_default_model
 *   * IDLE -> REVOKING -> VERIFYING -> APPLYING -> IDLE, any failure -> FAILSAFE
 *   * sm_cs2u_model (own client; ROOT may name a target)
 *   * one MODEL-SWITCH line per switch
 *
 * The per-tick physics and its revoke/verify steps land in P2.  Until
 * CS16_PHYSICS_READY is 1 the command refuses cs16 outright, so nothing can be
 * stored that the build cannot honour.
 */

#define CS16_MODEL_NAME_LEN 16

void CS16_ModelsInit()
{
    if (g_hCS16Table == null)
        g_hCS16Table = new StringMap();
}

void CS16_ModelName(int model, char[] buf, int maxlen)
{
    switch (model)
    {
        case CS16_MODEL_BASELINE: strcopy(buf, maxlen, "baseline");
        case CS16_MODEL_CS2:      strcopy(buf, maxlen, "cs2");
        case CS16_MODEL_CS16:     strcopy(buf, maxlen, "cs16");
        default:                  strcopy(buf, maxlen, "unknown");
    }
}

int CS16_ModelParse(const char[] text)
{
    if (StrEqual(text, "baseline", false) || StrEqual(text, "native", false))
        return CS16_MODEL_BASELINE;
    if (StrEqual(text, "cs2", false))
        return CS16_MODEL_CS2;
    if (StrEqual(text, "cs16", false) || StrEqual(text, "cs1.6", false))
        return CS16_MODEL_CS16;
    return -1;
}

bool CS16_ModelAvailable()
{
    if (g_cvCS16Enable == null || !GetConVarBool(g_cvCS16Enable))
        return false;
    return (CS16_PHYSICS_READY != 0);
}

/* A stored cs16 choice on a build without physics must not become a silent
 * no-op; it degrades to cs2 and says so once per client. */
int CS16_ModelClamp(int model)
{
    if (model == CS16_MODEL_CS16 && !CS16_ModelAvailable())
        return CS16_MODEL_CS2;
    return model;
}

/* Parse one models.cfg into g_hCS16Table.  Returns false when the file cannot be
 * imported at all; per-entry problems stay soft (one bad entry is skipped). */
static bool CS16_ModelParseTable(const char[] path)
{
    KeyValues kv = new KeyValues("Models");
    if (!kv.ImportFromFile(path))
    {
        delete kv;
        return false;
    }

    int loaded = 0;
    if (kv.GotoFirstSubKey())
    {
        do
        {
            char steam[CS16_MAX_STEAMID];
            char name[CS16_MODEL_NAME_LEN];
            kv.GetSectionName(steam, sizeof(steam));
            kv.GetString("model", name, sizeof(name), "cs2");

            int model = CS16_ModelParse(name);
            if (model < 0)
            {
                PrintToServer("%s CS16-CONFIG-BAD %s=unknown model '%s' (entry skipped)",
                              CS2U_PREFIX, steam, name);
                continue;
            }
            g_hCS16Table.SetValue(steam, model);
            loaded++;
        }
        while (kv.GotoNextKey());
    }
    delete kv;

    PrintToServer("%s CS16-CONFIG loaded=%d path=%s", CS2U_PREFIX, loaded, path);
    return true;
}

void CS16_ModelLoadAll()
{
    CS16_ModelsInit();
    g_hCS16Table.Clear();

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), CS16_MODELS_PATH);
    char bak[PLATFORM_MAX_PATH];
    Format(bak, sizeof(bak), "%s.bak", path);

    /* Crash window left by the retired writer (it moved the live file to .bak before
     * exporting, so a process death in between left no main file at all).  Nothing
     * writes this file since 1.0.46, but an upgraded server may still BE in that state,
     * and the recovery costs one stat + one rename.  Same shape as cs2u_config.sp. */
    if (!FileExists(path) && FileExists(bak))
    {
        if (RenameFile(path, bak))
            PrintToServer("%s CS16-CONFIG-RESTORED-FROM-BAK %s", CS2U_PREFIX, path);
        else
            PrintToServer("%s CS16-CONFIG-BAK-RESTORE-FAILED %s", CS2U_PREFIX, bak);
    }

    if (!FileExists(path))
    {
        PrintToServer("%s CS16-CONFIG absent (%s); every client follows the default model",
                      CS2U_PREFIX, path);
        return;
    }

    if (CS16_ModelParseTable(path))
    {
        /* 1.0.46 (docs\65 §9): the table is READ-ONLY now.  It is still parsed so this
         * line can say how many per-player choices are being IGNORED -- an operator who
         * finds "my model keeps resetting" needs to see that the file is not being
         * consulted, not guess it. */
        StringMapSnapshot legacy = g_hCS16Table.Snapshot();
        PrintToServer("%s CS16-MODELS-LEGACY %s entries=%d ignored (per-player models retired in 1.0.46; every client follows cs16movement_default_model)",
                      CS2U_PREFIX, path, legacy.Length);
        delete legacy;
        return;
    }

    /* A rejected main file is usually a truncated export.  Try the .bak once, keep
     * the damaged file for forensics, and only then fall back to defaults. */
    if (FileExists(bak))
    {
        char corrupt[PLATFORM_MAX_PATH];
        Format(corrupt, sizeof(corrupt), "%s.corrupt", path);
        DeleteFile(corrupt);
        if (RenameFile(corrupt, path) && RenameFile(path, bak) && CS16_ModelParseTable(path))
        {
            PrintToServer("%s CS16-CONFIG-RECOVERED-FROM-BAK %s (corrupt kept at %s)",
                          CS2U_PREFIX, path, corrupt);
            return;
        }
    }

    /* Soft fail on purpose: one damaged table must not take the whole unified
     * config down with it (contrast: "settings" is fail-closed). */
    PrintToServer("%s CS16-CONFIG-BAD %s (ignored, defaults in use)", CS2U_PREFIX, path);
}

/* CS16_ModelSaveAll() was removed in 1.0.46 (docs\65 §9): nothing writes
 * models.cfg any more.  The loader below stays -- it still repairs a .bak from the
 * days when the file was written, and it still parses the table so the startup log
 * can say how many legacy entries are being IGNORED instead of applied. */

void CS16_ModelHydrate(int client)
{
    g_eCS16Model[client] = CS16_MODEL_CS2;
    g_bCS16Explicit[client] = false;
    g_iCS16State[client] = CS16_STATE_IDLE;

    /* Seed the weapon base from the engine while it still owns the value. */
    float engineMax = GetEntPropFloat(client, Prop_Data, "m_flMaxspeed");
    if (engineMax > 1.0)
        g_fCS16Base[client] = engineMax;

    /* 1.0.46 (docs\65 §9): the movement model is GLOBAL now -- every client gets
     * cs16movement_default_model, and the per-SteamID table is no longer consulted.
     *
     * WHY: the table made "what the server runs" and "what this player runs" two
     * different questions with no way to see the answer from the server.  Turning the
     * movement source to cs2 left everyone who had ever been switched still carrying
     * cs16 as their stored intent (harmless while the enable says 0, but it came back
     * the moment the source went to cs1.6 again), and a fresh join inherited
     * default_model=2 and logged CS16-MODEL-DEGRADED on every connection.  "The server
     * is what I get" is the property the owner asked for; a hidden per-player override
     * is exactly what breaks it.
     *
     * A legacy entry is announced once per client instead of being applied, so an
     * upgraded server's models.cfg does not silently change behaviour. */
    char steam[CS16_MAX_STEAMID];
    if (g_hCS16Table != null && GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam)))
    {
        int stored = 0;
        if (g_hCS16Table.GetValue(steam, stored))
        {
            char sname[CS16_MODEL_NAME_LEN];
            CS16_ModelName(stored, sname, sizeof(sname));
            PrintToServer("%s CS16-MODEL-LEGACY-IGNORED client=%d steam=%s stored=%s (per-player models retired in 1.0.46; following the server)",
                          CS2U_PREFIX, client, steam, sname);
        }
    }

    if (g_cvCS16DefaultModel != null)
        g_eCS16Model[client] = CS16_ModelClamp(GetConVarInt(g_cvCS16DefaultModel));
}

void CS16_Fail(int client, const char[] reason)
{
    g_iCS16State[client] = CS16_STATE_FAILSAFE;
    g_iCS16Fails++;

    char steam[CS16_MAX_STEAMID];
    GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam));

    PrintToServer("%s MODEL-SWITCH client=%d steam=%s result=failsafe reason=%s",
                  CS2U_PREFIX, client, steam, reason);
    if (client > 0 && !IsFakeClient(client))
        PrintToChat(client, "%s cs1.6 model switch failed (%s); back on native movement",
                    CS2U_PREFIX, reason);
}

/**
 * ADR-3.  P1 has no layer to revoke or apply yet, so REVOKING/VERIFYING/APPLYING
 * are explicit bookkeeping steps that P2 fills in; the state ordering and the
 * FAILSAFE exit are already the ones the physics will use.
 */
bool CS16_ModelSwitch(int client, int want, bool persist)
{
    int old = g_eCS16Model[client];
    /* 1.0.75 (player-release): a model switch must not leave a cs2-model bhop
     * pair half-armed for the next command on the other model. */
    CS16_BhopAssistReset(client);
    /* `g_bCS16Explicit` stays as "this client chose something in this session" --
     * reported by CS16_ClientStatus and nothing else since the table retired. */

    g_iCS16State[client] = CS16_STATE_REVOKING;
    /* Release the previous layer's write bookkeeping first: from this point on
     * nothing in this module writes for the client, so the engine owns
     * m_flMaxspeed again. */
    if (old == CS16_MODEL_CS16)
        CS16_PhysicsReset(client);

    g_iCS16State[client] = CS16_STATE_VERIFYING;
    /* Read the property back instead of assuming the release worked; a client
     * whose cap is already nonsense (0 or negative) must not inherit a model
     * layer on top of it. */
    if (IsClientInGame(client) && IsPlayerAlive(client))
    {
        float mfs = GetEntPropFloat(client, Prop_Data, "m_flMaxspeed");
        if (mfs <= 0.0)
        {
            CS16_Fail(client, "verify m_flMaxspeed");
            return false;
        }
    }

    g_iCS16State[client] = CS16_STATE_APPLYING;
    g_eCS16Model[client] = want;
    g_bCS16Explicit[client] = true;

    /* 1.0.46 (docs\65 §9): `persist` no longer writes anything.  The parameter stays
     * in the signature because the native and the menu both pass it, but a switch is
     * SESSION-SCOPED now: it lasts until the client disconnects (or the map changes and
     * CS16_ModelHydrate runs again), and the server's cs16movement_default_model is
     * what everybody gets on the way in.  models.cfg is never written again, so "what
     * the server says" cannot drift from "what is stored" -- that drift used to survive
     * a restart. */
    if (persist)
    {
        char steam[CS16_MAX_STEAMID];
        GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), false);
        char wantName[CS16_MODEL_NAME_LEN];
        CS16_ModelName(want, wantName, sizeof(wantName));
        PrintToServer("%s CS16-MODEL-SESSION client=%d steam=%s model=%s (session only since 1.0.46)",
                      CS2U_PREFIX, client, steam, wantName);
    }

    g_iCS16State[client] = CS16_STATE_IDLE;
    g_iCS16Switches++;

    char from[CS16_MODEL_NAME_LEN];
    char to[CS16_MODEL_NAME_LEN];
    char steam[CS16_MAX_STEAMID];
    CS16_ModelName(old, from, sizeof(from));
    CS16_ModelName(want, to, sizeof(to));
    GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), false);

    PrintToServer("%s MODEL-SWITCH client=%d steam=%s %s->%s result=ok persist=%d",
                  CS2U_PREFIX, client, steam, from, to, persist);
    return true;
}

void CS16_ModelStatus(char[] buf, int maxlen)
{
    char def[CS16_MODEL_NAME_LEN];
    CS16_ModelName(g_cvCS16DefaultModel != null ? GetConVarInt(g_cvCS16DefaultModel) : -1,
                   def, sizeof(def));

    /* Kept in a local so the build does not warn about folding a constant
     * ternary; P2 flips the macro and this line starts reporting 1. */
    int physics = CS16_PHYSICS_READY;

    Format(buf, maxlen,
           "cs16: available=%d physics=%d default=%s switches=%d fails=%d detour_hits=%d",
           CS16_ModelAvailable() ? 1 : 0,
           physics,
           def, g_iCS16Switches, g_iCS16Fails, g_iCS16DetourHits);
}

void CS16_ClientStatus(int client, char[] buf, int maxlen)
{
    char model[CS16_MODEL_NAME_LEN];
    char steam[CS16_MAX_STEAMID];
    CS16_ModelName(g_eCS16Model[client], model, sizeof(model));
    GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), false);

    Format(buf, maxlen, "model=%s explicit=%d state=%d steam=%s",
           model, g_bCS16Explicit[client] ? 1 : 0, g_iCS16State[client], steam);
}

public Action CS16_Cmd_Model(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs2u_model <baseline|cs2|cs16> [#userid]",
                       CS2U_PREFIX);
        if (client > 0 && client <= MaxClients)
        {
            char buf[192];
            CS16_ClientStatus(client, buf, sizeof(buf));
            ReplyToCommand(client, "%s %s", CS2U_PREFIX, buf);
        }
        return Plugin_Handled;
    }

    char arg[16];
    GetCmdArg(1, arg, sizeof(arg));
    int want = CS16_ModelParse(arg);
    if (want < 0)
    {
        ReplyToCommand(client, "%s unknown model '%s' (baseline|cs2|cs16)", CS2U_PREFIX, arg);
        return Plugin_Handled;
    }

    int target = client;
    if (args >= 2)
    {
        if (!CheckCommandAccess(client, "sm_cs2u_model_other", ADMFLAG_ROOT))
        {
            ReplyToCommand(client, "%s setting another player's model needs ROOT", CS2U_PREFIX);
            return Plugin_Handled;
        }
        char who[64];
        GetCmdArg(2, who, sizeof(who));
        target = CS16_ResolvePlayer(client, who);
        if (target <= 0)
        {
            ReplyToCommand(client, "%s no client matches '%s' (use #userid, the client index, or a name)",
                           CS2U_PREFIX, who);
            return Plugin_Handled;
        }
    }

    if (target <= 0 || target > MaxClients || !IsClientInGame(target))
    {
        /* From the console CLIENT is 0, so "no such player" reads like a bug --
         * say what to type instead. */
        if (client == 0)
            ReplyToCommand(client, "%s from the console name a target: sm_cs2u_model <model> #<userid>", CS2U_PREFIX);
        else
            ReplyToCommand(client, "%s no such player; try sm_cs2u_model <model> #<userid>", CS2U_PREFIX);
        return Plugin_Handled;
    }

    if (want == CS16_MODEL_CS16 && !CS16_ModelAvailable())
    {
        ReplyToCommand(client,
                       "%s cs16 is not available in this build (physics lands in step 4 P2; cs16movement_enable=%d)",
                       CS2U_PREFIX, g_cvCS16Enable != null ? GetConVarInt(g_cvCS16Enable) : -1);
        return Plugin_Handled;
    }

    if (!CS16_ModelSwitch(target, want, true))
        return Plugin_Handled;

    char model[CS16_MODEL_NAME_LEN];
    CS16_ModelName(want, model, sizeof(model));
    ReplyToCommand(client, "%s model for %N = %s", CS2U_PREFIX, target, model);
    return Plugin_Handled;
}
