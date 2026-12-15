/**
 * cs2feel_sampling.sp -- additive CS2 ballistics sampler (schema
 * cs2feel.ballistics.v1).  Included by src/cs2feel.sp after the generated feel
 * core, so it sees the config loader and the measured punch table without
 * changing any generated file.
 *
 * WHAT IT ADDS
 *   The existing MOD-2/MOD-3/MOD-5 paths already consume the measured CS2
 *   per-shot punch table and the calibrated field-unit spread table.  They do
 *   not expose the remaining shipped-VData fields that describe the complete
 *   CS2 firing profile (cycle time, crouch/jump/land inaccuracy, recovery
 *   windows).  This module loads those fields for the six weapons that are
 *   BOTH configured and mapped in weapons.cfg, and exposes read-only:
 *
 *     CS2F_GetBallisticsProfile     full profile for one weapon id
 *     CS2F_GetBallisticsSample      one 1-based shot: punch row + profile
 *     CS2F_GetBallisticsCondition   one posture/condition inaccuracy
 *
 *   Values are kept in CS2 units (penalty units / seconds / degrees).  No
 *   conversion is applied here, because the corrected field-unit conversion
 *   remains owned by weapons.cfg + MOD-2.  No entity is written and no
 *   existing recoil/spread/ballistics state is touched.
 *
 * SCOPE / FAILURE SEMANTICS
 *   Only weapon ids whose weapons.cfg entry has a non-empty l4d2_class may
 *   have a profile.  An unknown, unmapped, duplicate or non-numeric entry
 *   fails the reload and keeps the previous table.  A missing/invalid file
 *   leaves profile count at zero; the existing feel behaviour is unchanged.
 *
 * ASCII only, matching the generated feel sources.
 */

#if defined _cs2feel_sampling_included
 #endinput
#endif
#define _cs2feel_sampling_included

#include "cs2feel_ballistics_sampling.inc"

#define CS2F_SAMPLE_SCHEMA "cs2feel.ballistics.v1"
#define CS2F_SAMPLE_CFG_FIELDS 14

enum CS2F_SampleCfgField
{
    CS2F_SampleCfg_CycleTime = 0,
    CS2F_SampleCfg_Spread,
    CS2F_SampleCfg_InaccuracyStand,
    CS2F_SampleCfg_InaccuracyMove,
    CS2F_SampleCfg_InaccuracyFire,
    CS2F_SampleCfg_InaccuracyCrouch,
    CS2F_SampleCfg_InaccuracyJump,
    CS2F_SampleCfg_InaccuracyJumpInitial,
    CS2F_SampleCfg_InaccuracyJumpApex,
    CS2F_SampleCfg_InaccuracyLand,
    CS2F_SampleCfg_RecoveryTimeStand,
    CS2F_SampleCfg_RecoveryTimeCrouch,
    CS2F_SampleCfg_RecoveryTimeStandFinal,
    CS2F_SampleCfg_RecoveryTimeCrouchFinal,
    CS2F_SampleCfg_Count
};

float g_fSampleCfg[CS2F_MAX_WEAPONS][CS2F_SampleCfgField];
bool  g_bSampleCfgReady[CS2F_MAX_WEAPONS];
float t_fSampleCfg[CS2F_MAX_WEAPONS][CS2F_SampleCfgField];
bool  t_bSampleCfgReady[CS2F_MAX_WEAPONS];
int   g_iSampleProfileCount = 0;
bool  g_bSampleTried = false;
char  g_sSampleError[CS2F_ERROR_LEN];

void CS2F_SampleSetError(const char[] fmt, any ...)
{
    VFormat(g_sSampleError, sizeof(g_sSampleError), fmt, 2);
}

void CS2F_SampleKey(int field, char[] out, int maxlen)
{
    switch (view_as<CS2F_SampleCfgField>(field))
    {
        case CS2F_SampleCfg_CycleTime:               strcopy(out, maxlen, "cycle_time");
        case CS2F_SampleCfg_Spread:                  strcopy(out, maxlen, "spread");
        case CS2F_SampleCfg_InaccuracyStand:         strcopy(out, maxlen, "inaccuracy_stand");
        case CS2F_SampleCfg_InaccuracyMove:          strcopy(out, maxlen, "inaccuracy_move");
        case CS2F_SampleCfg_InaccuracyFire:          strcopy(out, maxlen, "inaccuracy_fire");
        case CS2F_SampleCfg_InaccuracyCrouch:        strcopy(out, maxlen, "inaccuracy_crouch");
        case CS2F_SampleCfg_InaccuracyJump:          strcopy(out, maxlen, "inaccuracy_jump");
        case CS2F_SampleCfg_InaccuracyJumpInitial:   strcopy(out, maxlen, "inaccuracy_jump_initial");
        case CS2F_SampleCfg_InaccuracyJumpApex:      strcopy(out, maxlen, "inaccuracy_jump_apex");
        case CS2F_SampleCfg_InaccuracyLand:          strcopy(out, maxlen, "inaccuracy_land");
        case CS2F_SampleCfg_RecoveryTimeStand:       strcopy(out, maxlen, "recovery_time_stand");
        case CS2F_SampleCfg_RecoveryTimeCrouch:      strcopy(out, maxlen, "recovery_time_crouch");
        case CS2F_SampleCfg_RecoveryTimeStandFinal:  strcopy(out, maxlen, "recovery_time_stand_final");
        case CS2F_SampleCfg_RecoveryTimeCrouchFinal: strcopy(out, maxlen, "recovery_time_crouch_final");
        default:                                     out[0] = '\0';
    }
}

bool CS2F_SampleValueInRange(int field, float value)
{
    if (field == view_as<int>(CS2F_SampleCfg_CycleTime))
        return value >= 0.01 && value <= 2.0;
    return value >= 0.0 && value <= 10.0;
}

bool CS2F_SampleGetCfg(int id, int field, float &value)
{
    if (id < 1 || id > CS2F_MAX_WEAPONS || !g_bSampleCfgReady[id - 1])
        return false;
    if (field < 0 || field >= CS2F_SAMPLE_CFG_FIELDS)
        return false;
    value = g_fSampleCfg[id - 1][field];
    return true;
}

/**
 * Load the profile file atomically.  Parse into scratch storage, validate all
 * entries against the live weapons.cfg mapping, then swap.  Any failure keeps
 * the previous table (including the initial empty table).
 */
bool CS2F_SampleLoadConfig()
{
    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), CS2F_SAMPLE_CFG);

    if (!CS2F_ConfigIsReady())
    {
        CS2F_SampleSetError("weapons.cfg is not ready");
        return false;
    }

    KeyValues kv = new KeyValues("");
    if (!kv.ImportFromFile(path))
    {
        CS2F_SampleSetError("cannot read %s", path);
        delete kv;
        return false;
    }

    if (!CS2F_ConfigEnterRoot(kv, "CS2FeelBallistics") || !kv.JumpToKey("meta"))
    {
        CS2F_SampleSetError("%s: missing CS2FeelBallistics.meta", path);
        delete kv;
        return false;
    }

    char schema[CS2F_CLASS_LEN];
    kv.GetString("schema", schema, sizeof(schema), "");
    if (!StrEqual(schema, CS2F_SAMPLE_SCHEMA))
    {
        CS2F_SampleSetError("%s: schema '%s' != '%s'", path, schema, CS2F_SAMPLE_SCHEMA);
        delete kv;
        return false;
    }

    char countText[CS2F_CLASS_LEN];
    int declared = -1;
    kv.GetString("weapon_count", countText, sizeof(countText), "");
    if (!CS2F_ConfigParseSeed(countText, declared) || declared < 1)
    {
        CS2F_SampleSetError("%s: meta.weapon_count missing or invalid", path);
        delete kv;
        return false;
    }

    if (!CS2F_ConfigEnterRoot(kv, "CS2FeelBallistics") || !kv.JumpToKey("Weapons") || !kv.GotoFirstSubKey())
    {
        CS2F_SampleSetError("%s: missing CS2FeelBallistics.Weapons entries", path);
        delete kv;
        return false;
    }

    for (int i = 0; i < CS2F_MAX_WEAPONS; i++)
    {
        t_bSampleCfgReady[i] = false;
        for (int f = 0; f < CS2F_SAMPLE_CFG_FIELDS; f++)
            t_fSampleCfg[i][f] = 0.0;
    }

    StringMap seen = new StringMap();
    int count = 0;
    bool ok = true;

    do
    {
        if (!ok)
            break;

        char name[CS2F_CLASS_LEN];
        if (!kv.GetSectionName(name, sizeof(name)) || name[0] == '\0')
        {
            CS2F_SampleSetError("%s: empty weapon section name", path);
            ok = false;
            break;
        }

        int dummy = 0;
        if (seen.GetValue(name, dummy))
        {
            CS2F_SampleSetError("%s: duplicate weapon section '%s'", path, name);
            ok = false;
            break;
        }
        seen.SetValue(name, 1, true);

        int id = CS2F_ConfigWeaponIdBySource(name);
        if (id <= 0)
        {
            CS2F_SampleSetError("%s: '%s' is not in weapons.cfg", path, name);
            ok = false;
            break;
        }

        char cls[CS2F_CLASS_LEN];
        CS2F_ConfigGetL4D2Class(id, cls, sizeof(cls));
        if (cls[0] == '\0')
        {
            CS2F_SampleSetError("%s: '%s' is not mapped to an L4D2 class", path, name);
            ok = false;
            break;
        }

        if (t_bSampleCfgReady[id - 1])
        {
            CS2F_SampleSetError("%s: duplicate weapon id %d", path, id);
            ok = false;
            break;
        }

        for (int f = 0; f < CS2F_SAMPLE_CFG_FIELDS; f++)
        {
            char key[CS2F_CLASS_LEN];
            CS2F_SampleKey(f, key, sizeof(key));

            char text[CS2F_CLASS_LEN];
            kv.GetString(key, text, sizeof(text), CS2F_MISSING_STR);
            if (StrEqual(text, CS2F_MISSING_STR))
            {
                CS2F_SampleSetError("%s: %s missing %s", path, name, key);
                ok = false;
                break;
            }

            float value;
            if (!CS2F_ConfigParseNumber(text, value))
            {
                CS2F_SampleSetError("%s: %s.%s is not a number ('%s')", path, name, key, text);
                ok = false;
                break;
            }
            if (!CS2F_SampleValueInRange(f, value))
            {
                CS2F_SampleSetError("%s: %s.%s out of range (%s)", path, name, key, text);
                ok = false;
                break;
            }
            t_fSampleCfg[id - 1][f] = value;
        }
        if (!ok)
            break;

        t_bSampleCfgReady[id - 1] = true;
        count++;
    } while (kv.GotoNextKey());

    delete seen;
    delete kv;

    if (!ok)
        return false;

    if (count != declared)
    {
        CS2F_SampleSetError("%s: meta.weapon_count=%d != parsed %d", path, declared, count);
        return false;
    }

    /* Atomic swap. */
    for (int i = 0; i < CS2F_MAX_WEAPONS; i++)
    {
        g_bSampleCfgReady[i] = t_bSampleCfgReady[i];
        for (int f = 0; f < CS2F_SAMPLE_CFG_FIELDS; f++)
            g_fSampleCfg[i][f] = t_fSampleCfg[i][f];
    }
    g_iSampleProfileCount = count;
    g_sSampleError[0] = '\0';
    return true;
}

bool CS2F_SampleGetProfile(int id, float out[CS2F_BallisticsProfileField])
{
    if (id < 1 || id > CS2F_MAX_WEAPONS || !g_bSampleCfgReady[id - 1])
        return false;

    float p0[CS2F_Param_Count];
    float p1[CS2F_Param_Count];
    int recoilSeed = 0;
    int spreadSeed = 0;
    if (!CS2F_ConfigGetParams(id, p0, p1, recoilSeed, spreadSeed))
        return false;

    float cycle = 0.0;
    if (!CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_CycleTime), cycle) || cycle <= 0.0)
        return false;

    for (int i = 0; i < view_as<int>(CS2F_BallisticsProfile_Count); i++)
        out[i] = 0.0;

    out[CS2F_BallisticsProfile_CycleTime] = cycle;
    out[CS2F_BallisticsProfile_Rpm] = 60.0 / cycle;

    float v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_Spread), v);
    out[CS2F_BallisticsProfile_Spread] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyStand), v);
    out[CS2F_BallisticsProfile_InaccuracyStand] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyMove), v);
    out[CS2F_BallisticsProfile_InaccuracyMove] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyFire), v);
    out[CS2F_BallisticsProfile_InaccuracyFire] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyCrouch), v);
    out[CS2F_BallisticsProfile_InaccuracyCrouch] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyJump), v);
    out[CS2F_BallisticsProfile_InaccuracyJump] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyJumpInitial), v);
    out[CS2F_BallisticsProfile_InaccuracyJumpInitial] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyJumpApex), v);
    out[CS2F_BallisticsProfile_InaccuracyJumpApex] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_InaccuracyLand), v);
    out[CS2F_BallisticsProfile_InaccuracyLand] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_RecoveryTimeStand), v);
    out[CS2F_BallisticsProfile_RecoveryTimeStand] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_RecoveryTimeCrouch), v);
    out[CS2F_BallisticsProfile_RecoveryTimeCrouch] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_RecoveryTimeStandFinal), v);
    out[CS2F_BallisticsProfile_RecoveryTimeStandFinal] = v;
    CS2F_SampleGetCfg(id, view_as<int>(CS2F_SampleCfg_RecoveryTimeCrouchFinal), v);
    out[CS2F_BallisticsProfile_RecoveryTimeCrouchFinal] = v;

    out[CS2F_BallisticsProfile_RecoilMagnitude] = p0[CS2F_Param_RecoilMagnitude];
    out[CS2F_BallisticsProfile_RecoilMagnitudeVariance] = p0[CS2F_Param_RecoilMagnitudeVariance];
    out[CS2F_BallisticsProfile_RecoilAngle] = p0[CS2F_Param_RecoilAngle];
    out[CS2F_BallisticsProfile_RecoilAngleVariance] = p0[CS2F_Param_RecoilAngleVariance];
    out[CS2F_BallisticsProfile_RecoilSeed] = float(recoilSeed);
    out[CS2F_BallisticsProfile_PunchCount] = float(CS2F_ConfigPunchCount(id));
    out[CS2F_BallisticsProfile_PunchCycle] = float(CS2F_ConfigPunchCycle(id));
    return true;
}

bool CS2F_SampleGetShot(int id, int shot, bool wrap, float out[CS2F_BallisticsSampleField])
{
    if (id < 1 || id > CS2F_MAX_WEAPONS || !g_bSampleCfgReady[id - 1] || shot <= 0)
        return false;

    int count = CS2F_ConfigPunchCount(id);
    int cycle = CS2F_ConfigPunchCycle(id);
    if (count <= 0)
        return false;

    int rawRow = shot - 1;
    int row = CS2F_PunchRowWrap(rawRow, count, cycle, wrap);
    if (row < 0 || row >= count)
        return false;

    float pitch, yaw, velPitch, velYaw;
    if (!CS2F_ConfigGetPunch(id, row, pitch, yaw, velPitch, velYaw))
        return false;

    float profile[CS2F_BallisticsProfileField];
    if (!CS2F_SampleGetProfile(id, profile))
        return false;

    for (int i = 0; i < view_as<int>(CS2F_BallisticsSample_Count); i++)
        out[i] = 0.0;

    out[CS2F_BallisticsSample_Pitch] = pitch;
    out[CS2F_BallisticsSample_Yaw] = yaw;
    out[CS2F_BallisticsSample_VelPitch] = velPitch;
    out[CS2F_BallisticsSample_VelYaw] = velYaw;
    out[CS2F_BallisticsSample_FireInterval] = profile[CS2F_BallisticsProfile_CycleTime];
    out[CS2F_BallisticsSample_Rpm] = profile[CS2F_BallisticsProfile_Rpm];
    out[CS2F_BallisticsSample_Spread] = profile[CS2F_BallisticsProfile_Spread];
    out[CS2F_BallisticsSample_InaccuracyStand] = profile[CS2F_BallisticsProfile_InaccuracyStand];
    out[CS2F_BallisticsSample_InaccuracyCrouch] = profile[CS2F_BallisticsProfile_InaccuracyCrouch];
    out[CS2F_BallisticsSample_InaccuracyMove] = profile[CS2F_BallisticsProfile_InaccuracyMove];
    out[CS2F_BallisticsSample_InaccuracyFire] = profile[CS2F_BallisticsProfile_InaccuracyFire];
    out[CS2F_BallisticsSample_InaccuracyJump] = profile[CS2F_BallisticsProfile_InaccuracyJump];
    out[CS2F_BallisticsSample_RecoveryTimeStand] = profile[CS2F_BallisticsProfile_RecoveryTimeStand];
    out[CS2F_BallisticsSample_RecoveryTimeCrouch] = profile[CS2F_BallisticsProfile_RecoveryTimeCrouch];
    out[CS2F_BallisticsSample_PunchRow] = float(row);
    out[CS2F_BallisticsSample_PunchRows] = float(count);
    out[CS2F_BallisticsSample_PunchCycle] = float(cycle);
    return true;
}

bool CS2F_SampleGetCondition(int id, int condition, float &inaccuracy, float &recovery)
{
    inaccuracy = 0.0;
    recovery = 0.0;
    if (id < 1 || id > CS2F_MAX_WEAPONS || !g_bSampleCfgReady[id - 1])
        return false;

    float profile[CS2F_BallisticsProfileField];
    if (!CS2F_SampleGetProfile(id, profile))
        return false;

    switch (view_as<CS2F_BallisticsCondition>(condition))
    {
        case CS2F_BallisticsCondition_Stand:
        {
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyStand];
            recovery = profile[CS2F_BallisticsProfile_RecoveryTimeStand];
        }
        case CS2F_BallisticsCondition_Crouch:
        {
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyCrouch];
            recovery = profile[CS2F_BallisticsProfile_RecoveryTimeCrouch];
        }
        case CS2F_BallisticsCondition_Move:
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyMove];
        case CS2F_BallisticsCondition_Jump:
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyJump];
        case CS2F_BallisticsCondition_JumpInitial:
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyJumpInitial];
        case CS2F_BallisticsCondition_JumpApex:
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyJumpApex];
        case CS2F_BallisticsCondition_Land:
            inaccuracy = profile[CS2F_BallisticsProfile_InaccuracyLand];
        default:
            return false;
    }
    return true;
}

/* ---- native callbacks ---------------------------------------------------- */

public int Native_CS2F_Sample_ProfileCount(Handle plugin, int numParams)
{
    return g_iSampleProfileCount;
}

public int Native_CS2F_Sample_Profile(Handle plugin, int numParams)
{
    int id = GetNativeCell(1);
    float out[CS2F_BallisticsProfileField];
    if (!CS2F_SampleGetProfile(id, out))
        return 0;
    SetNativeArray(2, out, sizeof(out));
    return 1;
}

public int Native_CS2F_Sample_Shot(Handle plugin, int numParams)
{
    int id = GetNativeCell(1);
    int shot = GetNativeCell(2);
    bool wrap = GetNativeCell(3) != 0;
    float out[CS2F_BallisticsSampleField];
    if (!CS2F_SampleGetShot(id, shot, wrap, out))
        return 0;
    SetNativeArray(4, out, sizeof(out));
    return 1;
}

public int Native_CS2F_Sample_Condition(Handle plugin, int numParams)
{
    int id = GetNativeCell(1);
    int condition = GetNativeCell(2);
    float inaccuracy = 0.0;
    float recovery = 0.0;
    if (!CS2F_SampleGetCondition(id, condition, inaccuracy, recovery))
        return 0;
    SetNativeCellRef(3, inaccuracy);
    SetNativeCellRef(4, recovery);
    return 1;
}

/* ---- startup / commands -------------------------------------------------- */

public void CS2F_SamplingStart()
{
    if (g_bSampleTried)
        return;
    g_bSampleTried = true;

    if (CS2F_SampleLoadConfig())
        LogToFileEx("cs2feel_sampling.log", "SAMPLING-CONFIG-OK profiles=%d", g_iSampleProfileCount);
    else
        LogToFileEx("cs2feel_sampling.log", "SAMPLING-CONFIG-FAIL %s", g_sSampleError);

    RegAdminCmd("sm_cs2feel_sample", CS2F_Cmd_Sample, ADMFLAG_ROOT,
                "Print one CS2 ballistics sample row (weapon id or source name)");
    RegAdminCmd("sm_cs2feel_samplingtest", CS2F_Cmd_SamplingTest, ADMFLAG_ROOT,
                "Run the CS2 ballistics sampler self-test");
    RegAdminCmd("sm_cs2feel_samplingreload", CS2F_Cmd_SamplingReload, ADMFLAG_CONFIG,
                "Reload configs/cs2feel/ballistics_sampling.cfg");
}

public Action CS2F_Cmd_SamplingReload(int client, int args)
{
    bool ok = CS2F_SampleLoadConfig();
    ReplyToCommand(client, "[CS2Feel] SAMPLING-RELOAD %s profiles=%d%s%s",
                   ok ? "OK" : "FAIL", g_iSampleProfileCount,
                   ok ? "" : " error=", ok ? "" : g_sSampleError);
    return Plugin_Handled;
}

public Action CS2F_Cmd_Sample(int client, int args)
{
    char name[CS2F_CLASS_LEN];
    int id = 0;
    int shot = 1;
    bool wrap = true;

    if (args >= 1)
    {
        GetCmdArg(1, name, sizeof(name));
        id = CS2F_ConfigWeaponIdBySource(name);
        if (id <= 0)
            id = StringToInt(name);
    }
    else
    {
        id = CS2F_ConfigWeaponIdBySource("weapon_ak47");
    }
    char arg[32];
    if (args >= 2)
    {
        GetCmdArg(2, arg, sizeof(arg));
        shot = StringToInt(arg);
    }
    if (args >= 3)
    {
        GetCmdArg(3, arg, sizeof(arg));
        wrap = StringToInt(arg) != 0;
    }

    if (id <= 0 || id > CS2F_MAX_WEAPONS)
    {
        ReplyToCommand(client, "[CS2Feel] SAMPLE usage: sm_cs2feel_sample <source_name|id> [shot] [wrap=1]");
        return Plugin_Handled;
    }

    float out[CS2F_BallisticsSampleField];
    if (!CS2F_SampleGetShot(id, shot, wrap, out))
    {
        ReplyToCommand(client, "[CS2Feel] SAMPLE-MISS id=%d shot=%d wrap=%d", id, shot, wrap ? 1 : 0);
        return Plugin_Handled;
    }

    ReplyToCommand(client,
        "[CS2Feel] SAMPLE id=%d shot=%d row=%.0f/%.0f cycle=%.0f pitch=%.6f yaw=%.6f vel_pitch=%.6f vel_yaw=%.6f cycle_time=%.6f rpm=%.3f spread=%.6f stand=%.6f crouch=%.6f move=%.6f fire=%.6f jump=%.6f rec_stand=%.6f rec_crouch=%.6f",
        id, shot, out[CS2F_BallisticsSample_PunchRow], out[CS2F_BallisticsSample_PunchRows],
        out[CS2F_BallisticsSample_PunchCycle], out[CS2F_BallisticsSample_Pitch],
        out[CS2F_BallisticsSample_Yaw], out[CS2F_BallisticsSample_VelPitch],
        out[CS2F_BallisticsSample_VelYaw], out[CS2F_BallisticsSample_FireInterval],
        out[CS2F_BallisticsSample_Rpm], out[CS2F_BallisticsSample_Spread],
        out[CS2F_BallisticsSample_InaccuracyStand], out[CS2F_BallisticsSample_InaccuracyCrouch],
        out[CS2F_BallisticsSample_InaccuracyMove], out[CS2F_BallisticsSample_InaccuracyFire],
        out[CS2F_BallisticsSample_InaccuracyJump],
        out[CS2F_BallisticsSample_RecoveryTimeStand],
        out[CS2F_BallisticsSample_RecoveryTimeCrouch]);
    return Plugin_Handled;
}

public Action CS2F_Cmd_SamplingTest(int client, int args)
{
    char report[1024];
    CS2F_SampleSelfTest(report, sizeof(report));
    ReplyToCommand(client, "[CS2Feel] %s", report);
    LogToFileEx("cs2feel_sampling.log", "%s", report);
    return Plugin_Handled;
}

/* ---- deterministic self-test --------------------------------------------- */

int CS2F_SampleSelfTest(char[] report, int maxlen)
{
    int checks = 0;
    int fails = 0;
    char detail[256];
    detail[0] = '\0';

    checks++;
    if (g_iSampleProfileCount != 13)
    {
        fails++;
        Format(detail, sizeof(detail), "profiles=%d ", g_iSampleProfileCount);
    }

    int ak = CS2F_ConfigWeaponIdBySource("weapon_ak47");
    checks++;
    if (ak <= 0)
    {
        fails++;
        StrCat(detail, sizeof(detail), "ak_id ");
    }
    else
    {
        float p[CS2F_BallisticsProfileField];
        bool ok = CS2F_SampleGetProfile(ak, p);

        checks++;
        if (!ok || FloatAbs(p[CS2F_BallisticsProfile_CycleTime] - 0.1) > 1.0e-6 ||
            FloatAbs(p[CS2F_BallisticsProfile_Rpm] - 600.0) > 1.0e-3)
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_cadence ");
        }

        checks++;
        if (!ok || FloatAbs(p[CS2F_BallisticsProfile_InaccuracyCrouch] - 0.00481) > 1.0e-7 ||
            FloatAbs(p[CS2F_BallisticsProfile_InaccuracyJump] - 0.14076) > 1.0e-7 ||
            FloatAbs(p[CS2F_BallisticsProfile_RecoveryTimeStand] - 0.368) > 1.0e-7)
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_profile ");
        }

        checks++;
        if (!ok || CS2F_ConfigPunchCount(ak) != 128 || CS2F_ConfigPunchCycle(ak) != 64)
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_punch_shape ");
        }

        float shot[CS2F_BallisticsSampleField];
        checks++;
        if (!CS2F_SampleGetShot(ak, 1, true, shot) ||
            FloatAbs(shot[CS2F_BallisticsSample_FireInterval] - 0.1) > 1.0e-6)
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_shot1 ");
        }

        checks++;
        if (!CS2F_SampleGetShot(ak, 65, true, shot) ||
            shot[CS2F_BallisticsSample_PunchRow] < 64.0)
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_wrap ");
        }

        checks++;
        if (CS2F_SampleGetShot(ak, 129, false, shot))
        {
            fails++;
            StrCat(detail, sizeof(detail), "ak_nowrap_range ");
        }
    }

    int awp = CS2F_ConfigWeaponIdBySource("weapon_awp");
    checks++;
    if (awp <= 0)
    {
        fails++;
        StrCat(detail, sizeof(detail), "awp_id ");
    }
    else
    {
        float ap[CS2F_BallisticsProfileField];
        checks++;
        if (!CS2F_SampleGetProfile(awp, ap) ||
            FloatAbs(ap[CS2F_BallisticsProfile_CycleTime] - 1.455) > 1.0e-6 ||
            FloatAbs(ap[CS2F_BallisticsProfile_InaccuracyStand] - 0.0808) > 1.0e-7)
        {
            fails++;
            StrCat(detail, sizeof(detail), "awp_profile ");
        }
        /* AWP is view-only (1.0.81): the 1.42.0.1 host13 run read
           PredictableBaseAngle = 0 for all 192 shots while CsViewPunchAngle
           was non-zero, so the table carries camera kicks marked view_only. */
        checks++;
        if (CS2F_ConfigPunchCount(awp) != 64 || !CS2F_ConfigPunchViewOnly(awp))
        {
            fails++;
            StrCat(detail, sizeof(detail), "awp_viewonly_punch ");
        }
    }

    checks++;
    int unmapped = CS2F_ConfigWeaponIdBySource("weapon_famas");
    float tmp[CS2F_BallisticsProfileField];
    if (unmapped <= 0 || CS2F_SampleGetProfile(unmapped, tmp))
    {
        fails++;
        StrCat(detail, sizeof(detail), "unmapped_not_loaded ");
    }

    checks++;
    float inacc, rec;
    if (!CS2F_SampleGetCondition(ak, view_as<int>(CS2F_BallisticsCondition_Crouch), inacc, rec) ||
        FloatAbs(inacc - 0.00481) > 1.0e-7 || FloatAbs(rec - 0.305257) > 1.0e-7)
    {
        fails++;
        StrCat(detail, sizeof(detail), "crouch_condition ");
    }

    checks++;
    if (!CS2F_SampleGetCondition(ak, view_as<int>(CS2F_BallisticsCondition_Jump), inacc, rec) ||
        FloatAbs(inacc - 0.14076) > 1.0e-7 || rec != 0.0)
    {
        fails++;
        StrCat(detail, sizeof(detail), "jump_condition ");
    }

    Format(report, maxlen, "SAMPLINGTEST %s checks=%d fails=%d profiles=%d %s",
           (fails == 0) ? "PASS" : "FAIL", checks, fails, g_iSampleProfileCount, detail);
    return fails;
}
