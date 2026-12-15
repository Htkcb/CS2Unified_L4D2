/**
 * cs2unified.sp -- CS2Unified_L4D2 entry point.
 *
 * One .smx that contains:
 *   feel/      cs2feel 0.5.7-m11 modules (config / spread / recoil / ballistics)
 *   movement/  cs2movement modules (config / injury / water / move / crouch)
 *              -- do NOT restate its version here; this line once said 0.5.3 while CS2M_VERSION was 0.5.5.
 *   cs2u_*     unified management layer (core / params / config / modes / menu)
 *
 * The upstream modules are copied by tools/sync_sources.ps1 and mechanically
 * namespaced (see docs/01_符号映射表.md). This file owns the ONLY Plugin myinfo
 * and the ONLY public SourceMod callbacks; each upstream module exposes a
 * CS2F_/CS2M_-prefixed entry point that we dispatch to.
 *
 * Callback order is deliberate:
 *   OnPlayerRunCmd : movement first (cs16 rebuilds its movement basis from the
 *                    player's own angles[1]; cs2movement may consume IN_DUCK /
 *                    IN_JUMP), feel second (writes the recoil/ballistics
 *                    angles). Do not swap: feel's yaw write must not reach a
 *                    movement layer -- see the note inside the callback and
 *                    docs/51 section 5.7 (measured: cs1.6 clients were walking
 *                    along their own recoil).
 *   OnConfigsExecuted : movement first (validate + apply global sv_*), then the
 *                    unified layer schedules a short timer because AutoExecConfig
 *                    and cs2movement.cfg execute after this callback; persisted
 *                    unified settings must win last.
 */

#pragma semicolon 1
#pragma newdecls required

/* 1.0.42 (docs\53 stage C): NO `#include <dhooks>` here any more. SourceMod
 * binds every declared native at load time, so an include whose natives are
 * missing fails the load even if no code calls them -- which is exactly the
 * blast radius this split removes. The DHooks dependency belongs to the
 * movement package now (src\cs2movement.sp); the layer table merely REPORTS
 * the extension's state through core natives (LibraryExists / GetFeatureStatus).
 *
 * The engine sources (movement/, cs16movement_*, cs2movement_status.sp,
 * cs2movement_api.sp) are likewise no longer compiled in: they live in
 * cs2movement.smx, and every call into them goes through
 * src\cs2u_engine_link.sp. What stays here is feel (no DHooks, only gamedata)
 * and the management layer. */
#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <menus>

#define CS2U_VERSION "1.0.86"
/* CS2U_PREFIX moved into cs2movement_constants.inc (docs\54 D13): one define,
 * both compilation units, so the two plugins cannot drift apart on the one
 * string that makes their logs searchable together. */

/* ---- split contract: shared constants + the two engine links -------------- */
#include "cs2movement_constants.inc"
#include "cs2u_engine_link.sp"
#include "cs2u_feel_link.sp"
/* docs\54 stage 3: the optional marks for both packages, RENDERED from
 * tools\link_contract.json by tools\gen_engine_link.ps1.  At file scope because
 * SourcePawn 1.12 refuses #include inside a function body; AskPluginLoad2 calls
 * the generated function instead. */
#include "cs2u_link_marks.inc"

/* ---- unified management layer -------------------------------------------- */
#include "cs2u_shared.sp"   /* globals first: SourcePawn has no global forward refs */
#include "cs2u_visual.sp"
#include "cs2u_params.sp"
#include "cs2u_weapon.sp"   /* 1.0.11: per-weapon speed table (menu + chat input) */
#include "cs2u_env.sp"      /* 1.0.12: probe this server's tick + align to it */
/* 1.0.37: the layer availability table.  Included BEFORE cs2u_core.sp because the
 * status command reads it; it only touches globals that are already declared
 * above (feel readiness flags, the engine link), never the management layer --
 * a registry that depended on the layer it is meant to describe could not survive
 * the split (docs\49). */
#include "cs2u_layers.sp"
#include "cs2u_core.sp"
#include "cs2u_config.sp"
/* 1.0.45 (docs\56 phase 2b-2): cs2u_modes.sp is gone. The preset container and
 * the seven built-in presets went with it; the config keeps ONE table (the
 * current value of every managed parameter) and nothing else is remembered. */
#include "cs2u_menu.sp"

public Plugin myinfo =
{
    name        = "CS2Unified (L4D2)",
    author      = "CS2Unified_L4D2 project",
    description = "Merged CS2 gun feel (data layer + punch) and CS2 movement, with an admin chat menu and config persistence",
    version     = CS2U_VERSION,
    url         = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    /* 1.0.42 (docs\53 stage C): the DHooks gate MOVED to the movement package.
     * This plugin must load without dhooks.ext -- that is the entire point of
     * the split (feel needs only gamedata; management needs nothing), and the
     * layer table is what reports the dependency's absence from here on.
     *
     * What replaced the gate: every engine native this plugin calls is declared
     * in src\cs2u_engine_link.sp and marked optional here. An unbound optional
     * native is not a load failure; it is a call-time failure, and no call
     * happens without passing the link guard first (cs2u_engine_link.sp, gated
     * by verify). Marking is what makes "management live, movement dead
     * why=dep-missing" a loadable state instead of a crash. */
    /* The marks are RENDERED from tools\link_contract.json by
     * tools\gen_engine_link.ps1 (docs\54 stage 3). They used to be two
     * hand-written lists -- one per package -- and a declaration that missed its
     * mark turned "management live, movement dead" into a load failure, which is
     * the exact crash this split exists to remove. The same table row also
     * produces the link's declaration and the package's CreateNative call, so the
     * three cannot drift apart; verify.ps1 reruns the renderer with -Check and
     * still compares this set against the declarations name for name. */
    /* docs\78: the cs2-side "no ceiling" switch.  It is a plain ConVar read by the
     * manager (cs2u_params) because the movement package's cap cvars are clamped by
     * their own bounds; the toggle writes the caps themselves and restores them. */
    ConVar cvNoCap2 = CreateConVar("cs2movement_nocap", "0",
        "docs\\78: 1 = lift the cs2 model's speed ceilings (maxspeed / air wishspeed / bhop landing cap are pushed to the maximum this package allows: 1000 / 200 / 500). Managed by the unified layer, which saves and restores the three cvars. 0 = the ordinary caps.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    if (cvNoCap2 == null)

    CS2U_LinkMarkOptionals();

    /* Stage D moved the L4D2 refusal into each package; the management layer
     * keeps its own copy so a wrong-engine install fails with a sentence here
     * too, instead of half-loading three plugins. */
    if (GetEngineVersion() != Engine_Left4Dead2)
    {
        strcopy(error, err_max, "CS2Unified is a Left 4 Dead 2 plugin");
        return APLRes_SilentFailure;
    }
    if (late)
        LogMessage("LOAD-LATE unified layer loaded after other plugins");

    return APLRes_Success;
}

public void OnPluginStart()
{
    /* 1.0.42 (docs\53 stage C): the late DHooks gate (docs\43 §4) moved to the
     * movement package's OnPluginStart together with the load-time gate. The
     * link to the engine is a library lookup, not an extension test: */
    CS2UEngineLinkRefresh();
    LogMessage("ENGINE-LINK bound=%d (library cs2movement)", g_bEngineLink ? 1 : 0);

    /* 1.0.42 (stage D): the feel package is a third plugin now, so it gets its
     * own link and its own line.  Same alphabet rule as below: "cs2feel" sorts
     * before "cs2movement" and both before "cs2unified". */
    CS2UFeelLinkRefresh();
    LogMessage("FEEL-LINK bound=%d (library cs2feel)", g_bFeelLink ? 1 : 0);

    /* 1.0.42: feel and management only. The engine package creates its own
     * ConVars in its own OnPluginStart -- SourceMod's autoload walks the
     * plugins directory alphabetically, and "cs2movement" sorts before
     * "cs2unified", so the cs16movement_ and cs2movement_ ConVars this layer
     * validates against already exist here (the ordering guarantee the 1.0.23
     * fix needed, now between plugins instead of inside one; verify pins the
     * file names so a rename cannot silently break it).
     *
     * The engine lifecycle is the PACKAGE's to run, in every scenario: both
     * shipped (its callbacks drive the engine; this plugin never calls engine
     * lifecycle natives -- one driver, no double registration), package alone
     * (same), package absent (nothing to run; the link reports dep-missing).
     * Unified never calls CS2M_OnPluginStart or CS16_OnPluginStart and never
     * forwards engine lifecycle callbacks -- verify pins both directions.
     *
     * Stage D extends the same rule to feel: cs2feel.smx runs CS2F_OnPluginStart
     * itself (that is where its ConVars, config and signature check live), and
     * this plugin only reads through the feel link. */
    CS2U_OnPluginStart();

    PrintToServer("%s LOAD version=%s feel=%s movement=%s",
                  CS2U_PREFIX, CS2U_VERSION, CS2F_VERSION, CS2M_VERSION);

    /* Persisted settings must be in effect even when nothing else can run.
     *
     * On an empty L4D2 server the engine is hibernating, so SourceMod's frame
     * pump never turns: OnConfigsExecuted, OnGameFrame and every CreateTimer are
     * dead until the first human client connects (docs/06 L34, docs/28).  This
     * call is therefore the only apply that is guaranteed to happen at boot,
     * which is also why the movement module no longer registers an
     * AutoExecConfig (patches/movement_l34): that cfg executed after this point
     * and wrote the shipped defaults back over the table. */
    CS2U_ScheduleStartupPersist();

    /* 1.0.37: one boot line saying which layers came up, and a line for each one
     * that did not.  The gate above refuses the load outright when DHooks is
     * missing, so on a server that reaches this point the dhooks row is the only
     * one that can report a doubt rather than a fact -- which is exactly the
     * distinction the three-state table exists for (src\cs2u_layers.sp). */
    CS2U_LayersRefresh();
    CS2U_LayersLog();
}

public void OnAllPluginsLoaded()
{
    /* A late-loaded package (or a load order other than alphabetical) must be
     * noticed too: OnPluginStart's refresh ran before the package existed. */
    CS2UEngineLinkRefresh();
    LogMessage("ENGINE-LINK bound=%d (after all plugins loaded)", g_bEngineLink ? 1 : 0);
    CS2UFeelLinkRefresh();
    LogMessage("FEEL-LINK bound=%d (after all plugins loaded)", g_bFeelLink ? 1 : 0);
}

public void OnLibraryAdded(const char[] name)
{
    bool isMovement = StrEqual(name, "cs2movement");
    bool isFeel     = StrEqual(name, "cs2feel");
    if (!isMovement && !isFeel) return;
    /* 1.0.42 (docs\54 D4): the link coming up is NOT the same event as "the
     * package is usable".  Everything the boot path applied -- the persisted
     * table, the weapon-table cache, the tick adaptation -- ran while the link
     * was down, and none of it re-runs on its own.
     *
     * MEASURED 2026-12-11 on the bed, twice, and both measurements changed the
     * code:
     *   1. this forward DOES fire on a normal boot, ONCE PER LIBRARY (cs2movement
     *      and cs2feel each raise it), AFTER OnPluginStart already saw the library
     *      (bound=1 at :33, CATCHUP at :34) -- so it cannot key on "the event
     *      happened".  This is also why a healthy boot prints LAYERS-BOOT three
     *      times: once from OnPluginStart, then once per arriving package;
     *   2. it ALSO fires when the package is loaded but its contract tag is
     *      missing, where the link stays DOWN -- so it cannot key on `wasBound`
     *      either (that version re-applied the whole table for a package the
     *      dispatch is not allowed to call).
     * The rule is therefore the transition of the USABLE flag: catch up only on
     * false -> true.  A clean boot stays at one apply (PERSIST-STARTUP); the
     * late case gets PERSIST-LATE; a skewed package gets nothing but the
     * ENGINE-LINK-PARTIAL line.
     *
     * Stage D (docs\54 §4) adds the feel package to this dispatch: it owns the
     * other half of the same problem (tick adaptation + spread profile). */
    bool wasUsable = isMovement ? g_bEngineLink : g_bFeelLink;
    if (isMovement) CS2UEngineLinkRefresh();
    else            CS2UFeelLinkRefresh();
    CS2U_LayersRefresh();
    CS2U_LayersLog();
    bool nowUsable = isMovement ? g_bEngineLink : g_bFeelLink;
    if (wasUsable || !nowUsable)
        return;

    CS2U_EngineLinkCatchUp();
    LogMessage("ENGINE-LINK-CATCHUP pkg=%s", name);
}

public void OnLibraryRemoved(const char[] name)
{
    if (!StrEqual(name, "cs2movement") && !StrEqual(name, "cs2feel"))
        return;
    CS2UEngineLinkRefresh();
    CS2UFeelLinkRefresh();
    CS2U_LayersRefresh();
    CS2U_LayersLog();
}

public void OnConfigsExecuted()
{
    /* 1.0.42: CS2M_OnConfigsExecuted is the movement package's own callback now
     * (it fires for cs2movement.smx before this plugin's, same per-plugin
     * forward order the monolith guaranteed inside one plugin). */
    CS2U_OnConfigsExecuted();
}

public void OnMapStart()
{
    CS2U_BmodeQueryAllSoon();
    CS2U_OnMapStart();
    /* The map's configs (cs2movement.cfg via AutoExecConfig) run right after
     * this callback and overwrite the ConVars the persisted table owns, so the
     * apply has to be re-scheduled here to land after them. */
    CS2U_ScheduleStartupPersistDeferred();
    /* 1.0.12: re-assert the stored tick adaptation (it is not one of the 39
     * settings, so nothing else puts it back) and report a tick-rate change
     * instead of silently re-adapting. */
    CS2U_EnvOnMapStart();
    /* 1.0.42: CS16_OnMapStart moved out with the package. It only touches the
     * package's own state (weapons table, per-client model hydration, PostThink
     * re-arm) -- verified independent of the CS2U_* calls above before moving. */
}

public void OnGameFrame()
{
    /* Drives the deferred persisted-settings apply (see cs2u_core.sp).  This
     * only runs once the server is actually simulating, i.e. after the first
     * human client connects on a hibernating L4D2 server -- it is the safety net
     * for "someone joined and something rewrote a cvar", not the boot path. */
    CS2U_TickPersistApply();
    /* 1.0.42: the cs1.6 per-frame position channel (docs\31 C-1) is the
     * package's own OnGameFrame now. */
}

public void OnPluginEnd()
{
    /* 1.0.42: CS16_ShutdownHooks + CS2M_OnPluginEnd are the package's own
     * OnPluginEnd now -- the package owns its teardown, whatever order the
     * operator unloads in. If THIS plugin is unloaded while the package stays,
     * the engine keeps running standalone; if the package goes first, the
     * OnLibraryRemoved handler above refreshes the link so the dispatch below
     * stops calling unbound natives. */
    CS2U_OnPluginEnd();
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse,
                             float vel[3], float angles[3], int &weapon,
                             int &subtype, int &cmdnum, int &tickcount,
                             int &seed, int mouse[2])
{
    /* 1.0.81 view-only: keep this client's cs2u_aim_ratio at -1 while it holds
       AWP / SSG08 (per-client replicate), so its predicted fire cancels the
       camera-only kick. */
    CS2U_ViewOnlyTick(client);

    /* 1.0.39: MOVEMENT FIRST, feel second -- the reverse of 1.0.20..1.0.38.
     *
     * cs16 rebuilds its entire movement basis from angles[1]: it ignores the
     * engine's fmove/smove and derives g_fCS16Wish from the yaw itself
     * (cs16movement_physics.sp:337-353).  feel WRITES that same angle -- the
     * ballistics layer adds the recoil yaw offset -- so running feel first made
     * a cs1.6 client walk along its own recoil.  Measured on the bed with a
     * per-tick input trace (docs/51 5.7): wish tracks yaw one-to-one (6.484 vs 6.556
     * degrees of span) and lateral speed swings -8.92..+7.56 u/s while firing,
     * against 0.54 u/s of noise when not firing.
     *
     * The engine ignores a plugin's angle write-back (docs/51 5.6: path
     * identical with the yaw offset off and on, +-4.2 degrees for two seconds),
     * so a cs2 client never saw this.  Only cs16 did.  Movement first gives cs16
     * the player's own input, which is what a movement model should read.
     *
     * Safe because the read/write sets do not overlap:
     *   - movement never writes angles (no `angles[n] =` in movement/ or
     *     cs16movement*.sp), so feel's writes still take effect for the engine;
     *   - feel never reads vel, so movement's velocity work does not feed it;
     *   - the only button bits movement touches are IN_DUCK and IN_JUMP, and
     *     feel keys on IN_ATTACK -- the old note's fear (movement clears
     *     IN_DUCK, feel needs the fire bit) was two different bits.
     */
    Action moveResult;
    /* 1.0.20 step 4 (D-1): exactly one movement layer writes per tick.  A cs1.6
     * client bypasses CS2M_OnPlayerRunCmd entirely (no crouch model, no speed
     * enforce, no slide); the feel layers still run, because recoil and
     * ballistics are a shooting concern, not a movement model.
     * 1.0.42: the calls cross the package boundary through the link now -- with
     * the package absent the wrappers answer Continue/false, so the movement
     * leg simply does not run and feel keeps its unmodified order. */
    if (CS2UE_ShouldTakeOver(client))
        moveResult = CS2UE_OnRunCmd(client, buttons, vel, angles);
    else
        moveResult = CS2UE_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                                          weapon, subtype, cmdnum, tickcount,
                                          seed, mouse);

    /* 1.0.13: the feel layers are the only per-player path that used to run for
     * every team (movement has been survivor-gated since 0.4.7).  CS2U_ShouldRunFeel
     * skips ONLY the infected team, so survivors / spectators / unassigned clients
     * get exactly the pre-1.0.13 behaviour.  The switch exists so an operator can
     * go back to the ungated version without a rebuild. */
    Action feelResult = Plugin_Continue;
    if (CS2U_ShouldRunFeel(client))
        feelResult = CS2FE_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                                          weapon, subtype, cmdnum, tickcount,
                                          seed, mouse);

    if (feelResult == Plugin_Changed || moveResult == Plugin_Changed)
        return Plugin_Changed;
    if (feelResult == Plugin_Handled || moveResult == Plugin_Handled)
        return Plugin_Handled;
    return Plugin_Continue;
}

/* Note: there is no SourceMod OnPostThink forward (checked against the 1.12
 * includes). Movement installs SDKHook_PostThink per client inside
 * CS2M_OnClientPutInServer, so no dispatch is needed here. */

public void OnClientPutInServer(int client)
{
    CS2U_ViewOnlyReset(client);
    /* 1.0.42: per-client engine state (movement slot init, cs1.6 model hydrate)
     * is the package's own OnClientPutInServer now. */
    /* trajectory mode auto policy: ask this client whether it runs the aim-sync
     * module (its own ConVar); the answer feeds CS2U_BmodeEffective(). */
    CS2U_BmodeQuerySoon(client);
}

public void OnClientDisconnect(int client)
{
    /* 1.0.42: per-client engine state resets are the packages' own callbacks.
     * Stage D moved the feel halves (recoil spray state, ballistics pending
     * shot) out of this function and into cs2feel.sp's OnClientDisconnect --
     * that is also what made them "unused" when the feel sources were compiled
     * on their own, which is how the asymmetry was found.  Keeping the call
     * here as well would reset the slot twice. */
    /* A half-typed weapon-speed edit must not survive into the next occupant
     * of this client slot. */
    CS2U_WeaponClearInput(client);
    /* Same rule for the aim-sync answer the trajectory policy reads (1.0.23). */
    CS2U_BmodeForgetClient(client);
    CS2U_ViewOnlyReset(client);
}

/* Chat entry is !cs2u (SourceMod maps it to sm_cs2u). Optional aliases
 * (!menu / !c2u) are opt-in via cs2u_menu_chat_alias 1; default 0 avoids
 * colliding with the many plugins that own !menu. */
public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs)
{
    return CS2U_OnClientSayCommand(client, command, sArgs);
}
