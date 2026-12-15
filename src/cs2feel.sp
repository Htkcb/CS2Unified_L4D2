/**
 * cs2feel.sp -- the feel engine package (docs\54 stage D, step 3).
 *
 * WHY A THIRD SMX
 * ---------------
 * Stage C moved movement + cs1.6 out because both are DHooks detours and a
 * sourcemod install without dhooks.ext refuses to load a plugin whose natives
 * cannot bind -- taking the feel layer with it, although feel installs no
 * detour at all (it writes netprops through gamedata offsets).  This file is
 * the other half of that argument: feel becomes loadable on its own, and the
 * management layer stops compiling it.
 *
 * STAGE D IS NOT FINISHED YET -- THIS FILE COMPILES, IT DOES NOT SHIP
 * ------------------------------------------------------------------
 * build.ps1 compiles it so the compiler proves on every run that the feel
 * sources need nothing from the management layer.  tools\package.ps1 does NOT
 * list it, so it never reaches a server while both halves still live in
 * cs2unified.smx: two plugins registering cs2feel_* and the same commands would
 * be a duplicate-registration bug, not a split.
 *
 * Shipping this file requires, in this order (docs\54 §4):
 *   step 4  src\cs2u_feel_link.sp -- the guarded native surface
 *   step 5  cs2unified.sp stops including "feel/", marks the natives optional
 *   step 6  the management call sites move onto the link
 *   step 9  package/deploy/ci list the third binary
 *
 * LIFECYCLE: this package owns its own start/stop.  It must NOT answer
 * OnPlayerRunCmd -- cs2unified.sp owns that forward and dispatches movement
 * first, feel second (docs\52's measured order); a second answerer would run
 * the feel layers twice per tick.  verify pins that absence.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

/* Cross-package compile-time text: CS2F_VERSION and this package's contract tag
 * both live in the shared include (patches\feel_constants moved the version out
 * of the generated tree; see docs\54 stage D step 1). */
#include "cs2movement_constants.inc"

/* The whole feel module: core pulls in config / spread / recoil / ballistics. */
#include "feel/cs2feel_core.sp"

/* Additive CS2 ballistics sampler (cs2feel.ballistics.v1).  Hand-written and
 * kept out of the generated src/feel tree; it only reads weapons.cfg, the
 * measured punch table and its own profile file, and exposes read-only natives. */
#include "cs2feel_sampling.sp"

/* docs\54 stage 3: the contract registrations, RENDERED from
 * tools\link_contract.json by tools\gen_engine_link.ps1.  At file scope because
 * SourcePawn 1.12 refuses #include inside a function body; AskPluginLoad2 calls
 * the generated function. */
#include "cs2feel_link_register.inc"

/* myinfo reads the macro the feel module owns, never a literal: the unified
 * entry's own header records the time a hand-typed upstream version went stale
 * ("this line once said 0.5.3 while CS2M_VERSION was 0.5.5"). */
public Plugin myinfo =
{
    name        = "CS2Feel (L4D2)",
    author      = "CS2Unified_L4D2",
    description = "CS2 gun feel: recoil, spread, ballistics, config (data layer + punch)",
    version     = CS2F_VERSION,
    url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    /* CS2F_AskPluginLoad2 refuses on anything that is not L4D2 and publishes the
     * seven natives the module has exported since it was a standalone plugin
     * (CS2F_IsActive / SignaturesValid / GetWeaponCount / GetMappedCount /
     * GetWeaponId / GetWeaponParams / GetNativeBaseline).  Those names are an
     * ABI: a rename here is a rename for every instrument that binds them. */
    APLRes result = CS2F_AskPluginLoad2(myself, late, error, err_max);
    if (result != APLRes_Success)
        return result;

    /* The library name is what a link asks for; the tag is the SURFACE version
     * (docs\54 D5).  A package built from a different tree keeps the name and
     * lacks the tag, which has to read as "engine absent" rather than raising
     * an unbound native on every tick. */
    RegPluginLibrary("cs2feel");
    RegPluginLibrary(CS2_CONTRACT_FEEL);

    /* ---- the surface the management layer calls (docs\54 stage D step 4) --
     * Seven names were already published by the module itself (CS2F_IsActive,
     * CS2F_SignaturesValid, CS2F_GetWeaponCount, CS2F_GetMappedCount,
     * CS2F_GetWeaponId, CS2F_GetWeaponParams, CS2F_GetNativeBaseline -- see
     * CS2F_AskPluginLoad2).  The fragment below adds the twelve symbols cs2u_*
     * used to reach by compiling this module: the hot path, the per-client reset,
     * the signature guard and its two diagnostics, and the two counts/selectors
     * the status block and the env page ask for.
     *
     * It is RENDERED from tools\link_contract.json by tools\gen_engine_link.ps1
     * (docs\54 stage 3), together with the declaration in cs2u_feel_link.sp and
     * the optional marks in cs2u_link_marks.inc.  The four module-owned natives
     * stay in the table but are not rendered here: the module publishes them and
     * a second CreateNative for the same name would fail at load.
     *
     * The native NAME may legally equal a function in this unit
     * (CS2F_VerifySignatures, CS2F_PrintStatus): only the string crosses the
     * boundary.  The callback carries the Native_ prefix, same as the movement
     * package. */
    CS2F_RegisterLinkNatives();

    /* Read-only ballistics sampler (schema cs2feel.ballistics.v1).  Separate
     * from the link-contract surface because it is a diagnostic/data API, not
     * part of the management hot path. */
    CreateNative("CS2F_GetBallisticsProfileCount", Native_CS2F_Sample_ProfileCount);
    CreateNative("CS2F_GetBallisticsProfile",      Native_CS2F_Sample_Profile);
    CreateNative("CS2F_GetBallisticsSample",       Native_CS2F_Sample_Shot);
    CreateNative("CS2F_GetBallisticsCondition",    Native_CS2F_Sample_Condition);

    return APLRes_Success;
}

/* ---- native callbacks ----------------------------------------------------
 * Same shape as the movement package's: move values, change nothing.  The two
 * by-reference groups (the runcmd's eleven parameters, the sig-error buffer)
 * are the ones that fail SILENTLY when a write-back is forgotten, so every
 * in-parameter is written back even when the module did not change it. */

public int Native_CS2F_VerifySignatures(Handle plugin, int numParams)
{
    CS2F_VerifySignatures();
    return g_bSigReady ? 1 : 0;
}

public int Native_CS2F_GetSigOffset(Handle plugin, int numParams)
{
    return g_iSpreadOffset;
}

public int Native_CS2F_GetSigError(Handle plugin, int numParams)
{
    /* Caller-owned buffer: clamp the caller's maxlen to OUR stack buffer before
     * copying, or a maxlen > sizeof(g_sSigError) reads past it silently. */
    int maxlen = GetNativeCell(2);
    if (maxlen > view_as<int>(sizeof(g_sSigError)))
        maxlen = view_as<int>(sizeof(g_sSigError));
    SetNativeString(1, g_sSigError, maxlen);
    return 0;
}

public int Native_CS2F_GetNativeCount(Handle plugin, int numParams)
{
    return CS2F_ConfigNativeCount();
}

public int Native_CS2F_GetSpreadProfile(Handle plugin, int numParams)
{
    return CS2F_SpreadProfile();
}

public int Native_CS2F_GetResolvedProfile(Handle plugin, int numParams)
{
    /* The selector values are deliberately the same numbers as the management
     * layer's CS2U_ENV_SEL_* (0/1/2/3/4); the env page passes one straight
     * through.  If either side ever renumbers, verify's env gates go red. */
    float hz = view_as<float>(GetNativeCell(1));
    return CS2F_SpreadProfileResolve(hz, GetNativeCell(2));
}

public int Native_CS2F_PrintStatus(Handle plugin, int numParams)
{
    CS2F_PrintStatus(GetNativeCell(1));
    return 0;
}

public int Native_CS2F_OnPlayerRunCmd(Handle plugin, int numParams)
{
    int client    = GetNativeCell(1);
    int buttons   = GetNativeCellRef(2);
    int impulse   = GetNativeCellRef(3);
    float vel[3], angles[3];
    GetNativeArray(4, vel, 3);
    GetNativeArray(5, angles, 3);
    int weapon    = GetNativeCellRef(6);
    int subtype   = GetNativeCellRef(7);
    int cmdnum    = GetNativeCellRef(8);
    int tickcount = GetNativeCellRef(9);
    int seed      = GetNativeCellRef(10);
    int mouse[2];
    GetNativeArray(11, mouse, 2);

    Action result = CS2F_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                                        weapon, subtype, cmdnum, tickcount,
                                        seed, mouse);

    /* angles in particular: the recoil layer writes the yaw offset into it, and
     * a forgotten write-back would silently stop the offset from reaching the
     * engine while every status command looked healthy. */
    SetNativeCellRef(2, buttons);
    SetNativeCellRef(3, impulse);
    SetNativeArray(4, vel, 3);
    SetNativeArray(5, angles, 3);
    SetNativeCellRef(6, weapon);
    SetNativeCellRef(7, subtype);
    SetNativeCellRef(8, cmdnum);
    SetNativeCellRef(9, tickcount);
    SetNativeCellRef(10, seed);
    SetNativeArray(11, mouse, 2);
    return view_as<int>(result);
}

public void OnPluginStart()
{
    CS2F_OnPluginStart();
    CS2F_SamplingStart();
    PrintToServer("%s FEEL-PKG load feel=%s", CS2U_PREFIX, CS2F_VERSION);
}

public void OnPluginEnd()
{
    CS2F_OnPluginEnd();
}

public void OnClientDisconnect(int client)
{
    /* Feel owns its own per-client state.  Standalone, these two calls are the
     * only consumers of CS2F_RecoilResetClient / CS2F_BallisticsResetClient --
     * the compiler said so the first time this file was built on its own, and
     * that is the asymmetry stage D exists to fix: the calls lived in the
     * management layer's OnClientDisconnect.
     *
     * Until step 6 removes that copy, a server running BOTH plugins resets the
     * slot twice.  Resetting per-client counters twice is idempotent; the
     * duplicate call is a transition artefact, not a behaviour change. */
    CS2F_RecoilResetClient(client);
    CS2F_BallisticsResetClient(client);
}

/* Note: there is no OnPlayerRunCmd here on purpose -- see the header. */
