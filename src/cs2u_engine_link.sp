/**
 * cs2u_engine_link.sp -- the ONE channel through which the management layer
 * touches the movement engine package.
 *
 * WHY THIS FILE EXISTS (docs\53 stage C)
 * --------------------------------------
 * Up to 1.0.41 the management layer compiled the engine sources, so every
 * CS2M_ / CS16_ call was a plain function call that could not fail. After the
 * split those calls cross a plugin boundary, and the whole point of the split
 * is that the boundary can be BROKEN -- cs2movement.smx refuses to load without
 * dhooks.ext while this plugin must stay up and say so (docs\53 stage D).
 *
 * So every engine call goes through a wrapper here that first asks one
 * question: is the package loaded?  If it is, the call is forwarded verbatim.
 * If it is not, the wrapper answers with a documented fallback instead of
 * raising a native error every call site. The fallbacks are deliberately
 * boring -- false, 0, no-op, Plugin_Continue -- because "the engine is not
 * there" must degrade to "the engine does nothing", not to invented behaviour.
 *
 * THE GATE THAT BACKS THIS UP (tools\verify.ps1)
 * ----------------------------------------------
 * Management files may not name a CS2M_ or CS16_ function outside this file,
 * and every wrapper must contain the guard. That converts "we remembered to
 * guard the call sites" from a review promise into a checkable property: a
 * future call added directly to cs2u_core.sp fails verify instead of failing
 * at runtime on a server that never installed the package.
 *
 * The natives are declared with the engine package's published names
 * (unchanged since Stage B -- tests\fixtures\split_probe.sp binds them by
 * name) and marked optional in cs2unified.sp's AskPluginLoad2, which is what
 * lets this plugin load before the package exists at all.
 */

#if defined _cs2u_engine_link_included
 #endinput
#endif
#define _cs2u_engine_link_included

/* The engine package's published native surface -- the members the management
 * layer actually calls. Names match cs2movement.sp's CreateNative calls exactly,
 * because BOTH SIDES ARE RENDERED from tools\link_contract.json by
 * tools\gen_engine_link.ps1 (docs\54 stage 3): the same row produces the
 * declaration below, the MarkNativeAsOptional mark in cs2u_link_marks.inc and the
 * CreateNative call in cs2movement_link_register.inc. Before that table existed
 * this was three hand-written copies of the same 32 names, and one rename in one
 * copy produced a plugin that compiled, passed review, and raised "Native is not
 * bound" at CALL time (docs\54 D1). verify.ps1 reruns the renderer with -Check,
 * so a hand edit to this fragment is a red gate. */
#include "cs2u_engine_link_natives.inc"

/* One flag, refreshed from the library registry. The registry answers two
 * different questions and the guard needs BOTH (docs\54 D5):
 *
 *   LibraryExists("cs2movement")            -- is a package loaded?
 *   LibraryExists(CS2_CONTRACT_MOVEMENT)   -- does it publish the surface this
 *                                              file declares?
 *
 * The second one exists because the first cannot tell an older build from this
 * one: both register the library, the older one publishes fewer natives, and a
 * call to a name it does not publish raises "Native is not bound" at CALL time.
 * MarkNativeAsOptional removes the load failure, not the call failure -- which
 * is the whole reason a split has a version-skew state to model at all.
 *
 * Refresh points: OnPluginStart, OnAllPluginsLoaded and the OnLibraryAdded/
 * Removed forwards in cs2unified.sp -- a hot unload of the package must be
 * noticed on the same event, not on the next status command. */
bool g_bEngineLink = false;
/* One line per SKEW EPISODE, not per refresh: three forwards call the refresh,
 * and the first refresh of a boot is not a transition (false -> false), which
 * is exactly the case that must still be reported.  Measured 2026-12-11 on the
 * bed: the transition-only version stayed silent on a server booted with a
 * tag-less package -- the one case the diagnostic exists for. */
bool g_bEngineLinkSkewLogged = false;

void CS2UEngineLinkRefresh()
{
    bool loaded  = LibraryExists("cs2movement");
    bool current = LibraryExists(CS2_CONTRACT_MOVEMENT);

    g_bEngineLink = loaded && current;

    if (loaded && !current)
    {
        if (!g_bEngineLinkSkewLogged)
        {
            g_bEngineLinkSkewLogged = true;
            LogError("ENGINE-LINK-PARTIAL package loaded but contract tag %s is missing -- cs2movement.smx and cs2unified.smx were not built from the same tree; movement and cs1.6 report dead until they are",
                     CS2_CONTRACT_MOVEMENT);
        }
    }
    else
    {
        /* Matched (or no package at all): the next skew is a new episode. */
        g_bEngineLinkSkewLogged = false;
    }
}

/* Reply fallback. CS2U_Reply lives in cs2u_core.sp, which is included AFTER
 * this file (SourcePawn has no global forward references), so the two lines of
 * channel selection are duplicated here rather than reordered around. Same
 * shape as the duplicate in cs2movement_status.sp: same prefix, same
 * chat/console choice, on purpose. */
void CS2UEngineLinkReply(int client, const char[] fmt, any ...)
{
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 3);
    if (client > 0 && IsClientInGame(client))
        PrintToChat(client, "%s %s", CS2U_PREFIX, buf);
    else
        PrintToServer("%s %s", CS2U_PREFIX, buf);
}

/* ---- wrappers -------------------------------------------------------------
 * Uniform shape, on purpose: guard first, forward second, nothing else. A
 * wrapper that "helpfully" pre-computes something before the guard would run
 * engine-shaped logic on a server without the engine.
 * -------------------------------------------------------------------------- */

bool CS2UE_CheckParamsReady()
{
    if (!g_bEngineLink) return false;
    return CS2M_CheckParamsReady();
}

int CS2UE_Cmd_SelfTest(int client, int args)
{
    if (!g_bEngineLink)
    {
        CS2UEngineLinkReply(client, "movement package not loaded (cs2movement.smx); self-test unavailable");
        return Plugin_Handled;
    }
    return CS2M_Cmd_SelfTest(client, args);
}

bool CS2UE_MoveApplyGlobal()
{
    if (!g_bEngineLink) return false;
    return CS2M_MoveApplyGlobal();
}

void CS2UE_MoveCheckSlideReadiness(const char[] where)
{
    if (!g_bEngineLink) return;
    CS2M_MoveCheckSlideReadiness(where);
}

bool CS2UE_MoveLicenceEnabled()
{
    if (!g_bEngineLink) return false;
    return CS2M_MoveLicenceEnabled();
}

void CS2UE_MoveReassertGlobal()
{
    if (!g_bEngineLink) return;
    CS2M_MoveReassertGlobal();
}

void CS2UE_MoveSetSpeedLicence(int client, float speed, float duckSpeed)
{
    if (!g_bEngineLink) return;
    CS2M_MoveSetSpeedLicence(client, speed, duckSpeed);
}

/* -1, not 0 (docs\54 D25): 0 is a legal count ("the gate never fired"), so the
 * old fallback made "no package" and "nothing was skipped" print the same
 * number in the team-gate line.  A negative value cannot be mistaken for a
 * measurement. */
int CS2UE_MoveSkipNotSurvivor()
{
    if (!g_bEngineLink) return -1;
    return CS2M_MoveSkipNotSurvivor();
}

void CS2UE_PrintStatus(int client)
{
    if (!g_bEngineLink)
    {
        CS2UEngineLinkReply(client, "movement: package not loaded (cs2movement.smx missing; layer table says dep-missing)");
        return;
    }
    CS2M_PrintStatus(client);
}

/* The cs1.6 layer owns ITS sentence too. A shared CS2UE_PrintStatus for both
 * would have printed the movement block twice and nothing for cs1.6 -- and the
 * compile, the call-shaped gate and a casual review would all have passed it,
 * because the names collide only in MEANING. Distinct wrappers, distinct
 * sentences, one rule: the wrapper name says which layer's text it prints. */
void CS2UE_Cs16PrintStatus(int client)
{
    if (!g_bEngineLink)
    {
        CS2UEngineLinkReply(client, "cs1.6: package not loaded (cs2movement.smx missing; layer table says dep-missing)");
        return;
    }
    CS16_PrintStatus(client);
}

void CS2UE_SetWeaponSpeed(const char[] cls, float speed)
{
    if (!g_bEngineLink) return;
    CS2M_SetWeaponSpeed(cls, speed);
}

bool CS2UE_WeaponSpeedLookup(const char[] cls, float &speed)
{
    if (!g_bEngineLink) return false;
    return CS2M_WeaponSpeedLookup(cls, speed);
}

/* Dispatch. Plugin_Continue on fallback is the honest answer: without the
 * engine package there is no movement model to run, and the caller's merge
 * logic treats Continue exactly like "nothing changed". */
Action CS2UE_OnPlayerRunCmd(int client, int &buttons, int &impulse,
                            float vel[3], float angles[3], int &weapon,
                            int &subtype, int &cmdnum, int &tickcount,
                            int &seed, int mouse[2])
{
    if (!g_bEngineLink) return Plugin_Continue;
    return CS2M_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                               weapon, subtype, cmdnum, tickcount,
                               seed, mouse);
}

bool CS2UE_ShouldTakeOver(int client)
{
    if (!g_bEngineLink) return false;
    return CS16_ShouldTakeOver(client);
}

/* Only reachable when ShouldTakeOver answered true, which the fallback makes
 * impossible when the package is absent -- the guard here is defence in depth,
 * not the primary line. */
Action CS2UE_OnRunCmd(int client, int &buttons, float vel[3], float angles[3])
{
    if (!g_bEngineLink) return Plugin_Continue;
    return CS16_OnRunCmd(client, buttons, vel, angles);
}

/* Model surface. BASELINE is "not chosen": with the package absent no client
 * has a model, which is exactly what BASELINE means (ADR-2), so the fallback
 * is the enum's own vocabulary rather than a new sentinel. */
int CS2UE_ModelOf(int client)
{
    if (!g_bEngineLink) return CS16_MODEL_BASELINE;
    return CS16_ModelOf(client);
}

/* docs\56 phase 3b: reload the cs1.6 weapon table after the menu rewrites it.
 * Fallback false = "no package, nothing to reload", same vocabulary as the rest. */
bool CS2UE_ReloadCs16Weapons()
{
    if (!g_bEngineLink) return false;
    return CS16_ReloadWeaponTable();
}

bool CS2UE_ModelAvailable()
{
    if (!g_bEngineLink) return false;
    return CS16_ModelAvailable();
}

bool CS2UE_ModelSwitch(int client, int want, bool persist)
{
    if (!g_bEngineLink) return false;
    return CS16_ModelSwitch(client, want, persist);
}

void CS2UE_ModelName(int model, char[] buf, int maxlen)
{
    if (!g_bEngineLink)
    {
        strcopy(buf, maxlen, "unavailable");
        return;
    }
    CS16_ModelName(model, buf, maxlen);
}

/* -1 is the native's own out-of-range answer, so "package absent" reads the
 * same as "no such client" to the one caller (the layer table's failsafe
 * count), which is correct: without the package there are no cs1.6 clients. */
int CS2UE_StateOf(int client)
{
    if (!g_bEngineLink) return -1;
    return CS16_StateOf(client);
}
