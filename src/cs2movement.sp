/**
 * cs2movement.sp -- the movement engine package (movement + the CS 1.6 model).
 *
 * WHY THIS FILE EXISTS
 * --------------------
 * Up to 1.0.39 these sources were compiled into cs2unified.sp, one .smx for
 * everything. That structure has one property this file is meant to remove:
 * both layers here are DHooks dynamic detours, and SourceMod refuses to load a
 * plugin whose natives cannot bind. So a server without dhooks.ext lost the
 * feel layer too, and feel installs no detour at all (docs\41 section 9,
 * docs\51 section 2).
 *
 * STAGE A: the sources compile as their own plugin, proving they need nothing
 * from the management layer. Stage C (1.0.42) is what actually ships this file,
 * together with the native surface the management layer calls through
 * src\cs2u_engine_link.sp.
 *
 * LIFECYCLE OWNERSHIP (stage C, the rule that keeps one driver per event)
 * -----------------------------------------------------------------------
 * This package owns EVERY engine lifecycle callback, unconditionally:
 * OnPluginStart creates the ConVars and installs the detours, OnConfigsExecuted
 * / OnMapStart / OnGameFrame / OnClientPutInServer / OnClientDisconnect /
 * OnPluginEnd drive the engine. The unified plugin NEVER calls engine lifecycle
 * natives -- it only dispatches OnPlayerRunCmd and consumes services through
 * the link. SourceMod fires lifecycle forwards per plugin in load order, and
 * the autoload walks the plugins directory alphabetically: "cs2movement"
 * sorts before "cs2unified", so the ConVars exist before the management layer
 * validates its persisted settings against them (the 1.0.23 ordering fix,
 * now guaranteed between plugins instead of inside one).
 *
 * This file still does not answer OnPlayerRunCmd: the unified plugin owns that
 * forward and reaches CS16_OnRunCmd / CS2M_OnPlayerRunCmd as natives. A second
 * plugin answering it would run the movement model twice per tick, and a gate
 * fails if any extra callback appears here.
 *
 * The only management-side symbol these sources ever used was CS2U_PREFIX, and
 * it is a #define, not a symbol (39 uses, all inside cs16movement*.sp). It is
 * repeated below rather than imported: importing it would be a compile-time
 * dependency on the file we are separating from.
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <dhooks>

/* The operator-facing prefix comes from cs2movement_constants.inc (docs\54
 * D13): it used to be repeated here with a comment asking the next person to
 * keep the two copies equal.  One define, included by both entries, cannot
 * drift; verify's "no management symbol" gate allow-lists it by name. */

/* Order matters and mirrors the single-package build: movement defines the
 * CS2M_ surface the cs1.6 model calls (licence channel, survivor predicate,
 * pointer->slot), so it goes first. */
#include "movement/cs2movement.sp"

#include "cs16movement_shared.sp"
#include "cs16movement.sp"
#include "cs16movement_model.sp"
#include "cs16movement_physics.sp"

/* Status text and the last accessors live in files both entries can include. */
#include "cs2movement_status.sp"
#include "cs2movement_api.sp"

/* docs\54 stage 3: the management layer's contract registrations, RENDERED from
 * tools\link_contract.json by tools\gen_engine_link.ps1.  Included at file scope
 * because SourcePawn 1.12 refuses #include inside a function body; AskPluginLoad2
 * calls the generated function.  It has to sit after the Native_* callbacks it
 * names are declared -- which is why it is here and not at the top. */
#include "cs2movement_link_register.inc"

/* myinfo comes AFTER the includes on purpose.  The unified entry warns, in its
 * own header, that restating an upstream version by hand has already gone stale
 * once ("this line once said 0.5.3 while CS2M_VERSION was 0.5.5").  A literal
 * here would repeat that mistake on day one, so the field reads the macro the
 * movement module owns; a gate checks the two cannot drift because there is only
 * one of them. */
public Plugin myinfo =
{
    name        = "CS2Movement (L4D2)",
    author      = "CS2Unified_L4D2",
    description = "Movement engine + CS 1.6 model: per-player speed, crouch, slide, water, jump",
    version     = CS2M_VERSION,
    url         = ""
};

/* --------------------------------------------------------------------------
 * Load gate + native registration.  Both live here now, and both moved from
 * cs2unified.sp:
 *
 * The DHooks gate is the three-signal contract docs\43 section 4 measured
 * (LibraryExists / CanTestFeatures / FeatureStatus_Unavailable -- a bare
 * GetFeatureStatus answered non-available on a server where detours installed
 * fine, so the naive first version of this gate refused a working server).
 * It belongs to the package because the package is what installs detours; the
 * unified plugin must load WITHOUT dhooks.ext -- that blast radius is the
 * reason the split exists.
 *
 * CreateNative happens in AskPluginLoad2, not OnPluginStart, so the published
 * surface exists before ANY dependent plugin loads, whatever order the
 * operator loads in.  Callers declare these natives optional
 * (cs2unified.sp), so an absent package is a reportable state, not a crash.
 * -------------------------------------------------------------------------- */
public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
    bool extLoaded = LibraryExists("dhooks");
    bool canTest   = CanTestFeatures();
    FeatureStatus dhStatus = GetFeatureStatus(FeatureType_Native, "DHookCreateDetour");
    bool nativeMissing = canTest && (dhStatus == FeatureStatus_Unavailable);
    if (!extLoaded || nativeMissing)
    {
        LogError("DHOOKS-GATE loaded=%d canTest=%d status=%d refused",
                 extLoaded ? 1 : 0, canTest ? 1 : 0, view_as<int>(dhStatus));
        strcopy(error, err_max,
               "CS2Movement requires DHooks (dynamic detours): install addons/sourcemod/extensions/dhooks.ext, then reload. Without it the movement and cs1.6 layers cannot hook the engine. The unified plugin (cs2unified.smx) stays loadable and its layer table will report dep-missing.");
        return APLRes_Failure;
    }
    if (!canTest || dhStatus != FeatureStatus_Available)
    {
        /* Not fatal on purpose: the load-time status of a native this plugin has
         * not bound yet is not authoritative (docs\43 闂?). Keep it visible so a
         * future "detour will not install" report has something to correlate. */
        LogMessage("DHOOKS-GATE-SOFT loaded=1 canTest=%d status=%d (load-time status is not authoritative; the first detour call decides)",
                   canTest ? 1 : 0, view_as<int>(dhStatus));
    }

    /* The management layer's link asks for the package by this library name
     * (LibraryExists in cs2u_engine_link.sp). */
    RegPluginLibrary("cs2movement");
    /* ...and by this tag, which is the SURFACE version rather than the loaded
     * flag (docs\54 D5): an older package keeps the library name while its
     * native list is shorter, and the link has to see that as "engine absent"
     * instead of raising an unbound-native error per tick. */
    RegPluginLibrary(CS2_CONTRACT_MOVEMENT);

    /* The management layer's contract surface -- RENDERED from
     * tools\link_contract.json by tools\gen_engine_link.ps1 (docs\54 stage 3).
     * The declaration lives in cs2u_engine_link.sp and the optional mark in
     * cs2u_link_marks.inc; this is the registration half. One table, three
     * consumers, so a rename cannot reach one without the other two.
     *
     * This is also the file where D1 happened: CS2M_Cmd_SelfTest was declared in
     * the link and marked optional in cs2unified.sp, but no CreateNative ever
     * published it -- the menu's movement-self-test row answered "Native is not
     * bound" instead of running the test, and nothing failed to compile, because
     * "declared", "marked" and "registered" were three hand-kept lists.  The
     * rendered fragment is what makes that omission impossible now: the table row
     * IS the registration. */
    CS2M_RegisterLinkNatives();

    /* Outside the contract: the instrument and upstream-ABI surface.  These are
     * bound by tests\fixtures\split_probe.sp and by the cs1.6 probes, not by the
     * management layer, so they are published by hand here and must NOT be added
     * to tools\link_contract.json -- a second CreateNative for the same name
     * fails at load time. */
    CreateNative("CS16_ModelStatus",             Native_CS16_ModelStatus);
    CreateNative("CS2M_IsSurvivor",              Native_CS2M_IsSurvivor);
    CreateNative("CS2M_WaterFactorForLevel",     Native_CS2M_WaterFactorForLevel);
    CreateNative("CS2M_MoveLoadWeaponTable",     Native_CS2M_MoveLoadWeaponTable);
    CreateNative("CS2M_MoveWeaponSpeed",         Native_CS2M_MoveWeaponSpeed);
    CreateNative("CS2M_MoveCrouchSlideEnabled",  Native_CS2M_MoveCrouchSlideEnabled);
    CreateNative("CS2M_MoveCrouchSlideReady",    Native_CS2M_MoveCrouchSlideReady);
    CreateNative("CS2M_MoveDuckSpeedEnabled",    Native_CS2M_MoveDuckSpeedEnabled);
    CreateNative("CS2M_MoveSlideClientStatus",   Native_CS2M_MoveSlideClientStatus);

    return APLRes_Success;
}

public void OnPluginStart()
{
    /* Late re-test of the DHooks contract (docs\43 闂? follow-up), moved here
     * from cs2unified.sp's OnPluginStart with the load gate: by now binding is
     * done, so the query means something. An extension that is loaded but does
     * NOT publish DHookCreateDetour (the DHooks 1.x shape) is refused here
     * with a readable sentence instead of dying at the first
     * DHookCreateDetour call. The unified plugin is unaffected either way. */
    bool canTestLate = CanTestFeatures();
    FeatureStatus dhLate = GetFeatureStatus(FeatureType_Native, "DHookCreateDetour");
    LogMessage("DHOOKS-GATE-LATE canTest=%d status=%d",
               canTestLate ? 1 : 0, view_as<int>(dhLate));
    if (canTestLate && dhLate == FeatureStatus_Unavailable)
    {
        SetFailState("CS2Movement requires DHooks 2.x (dynamic detours): the extension is loaded but does not provide DHookCreateDetour. Update addons/sourcemod/extensions/dhooks.ext and reload.");
        return;
    }

    /* Engine init, unconditional -- this package owns its lifecycle (see the
     * header). Order within the engine mirrors the monolith: movement defines
     * the CS2M_ surface cs16 borrows, so it goes first. */
    CS2M_OnPluginStart();
    CS16_OnPluginStart();

        LogError("cs2movement_nocap could not be registered");


    PrintToServer("%s MOVEMENT-PKG load movement=%s", CS2U_PREFIX, CS2M_VERSION);
}

/* --------------------------------------------------------------------------
 * Natives: the split contract (docs/51 section 7).
 *
 * Every one of these is a wrapper, not a redesign: the function keeps its
 * single-package signature and the wrapper only moves values across the plugin
 * boundary.  By-reference parameters travel as cell refs, arrays as native
 * arrays, and BOTH must be written back -- writing back only the array is the
 * classic half-fix, and it fails silently because the caller keeps the old
 * scalar.
 *
 * Native string parameters are "caller-owned buffer", never a returned string:
 * spcomp 1.12 does not accept a string as a return type (docs/49).
 * -------------------------------------------------------------------------- */

public int Native_CS16_ModelStatus(Handle plugin, int numParams)
{
    char buf[512];
    CS16_ModelStatus(buf, sizeof(buf));

    /* The caller names the buffer size; this side owns the source size.  Passing
     * the caller's number straight to SetNativeString would let it read past
     * buf for any maxlen > sizeof(buf) -- an over-read that SourcePawn will not
     * diagnose, because it only knows the buffer it was given. */
    int maxlen = GetNativeCell(2);
    if (maxlen > view_as<int>(sizeof(buf)))
        maxlen = view_as<int>(sizeof(buf));

    SetNativeString(1, buf, maxlen);
    return 0;
}

public int Native_CS16_OnRunCmd(Handle plugin, int numParams)
{
    int client  = GetNativeCell(1);
    int buttons = GetNativeCellRef(2);

    float vel[3], angles[3];
    GetNativeArray(3, vel, 3);
    GetNativeArray(4, angles, 3);

    Action result = CS16_OnRunCmd(client, buttons, vel, angles);

    SetNativeCellRef(2, buttons);
    SetNativeArray(3, vel, 3);
    SetNativeArray(4, angles, 3);
    return view_as<int>(result);
}

public int Native_CS2M_OnPlayerRunCmd(Handle plugin, int numParams)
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

    Action result = CS2M_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                                        weapon, subtype, cmdnum, tickcount,
                                        seed, mouse);

    /* Write every by-reference parameter back.  A wrapper that returns the
     * Action but forgets one of these looks correct from the caller's side --
     * the call succeeds, the value simply does not change. */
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

/* The three simplest members of the contract, done first on purpose: they carry
 * no arrays and no by-reference parameters, so a failure here is a BINDING
 * failure and nothing else.  If these three do not answer from another plugin,
 * the whole native surface is worthless and the remaining 33 do not matter.
 *
 * Float returns travel as raw cells; `view_as<int>` is a reinterpretation, not a
 * conversion, and writing `int(...)` here would truncate 0.883 to 0 and still
 * look plausible in the log. */
public int Native_CS2M_IsSurvivor(Handle plugin, int numParams)
{
    return CS2M_IsSurvivor(GetNativeCell(1)) ? 1 : 0;
}

public int Native_CS2M_MoveLicenceEnabled(Handle plugin, int numParams)
{
    return CS2M_MoveLicenceEnabled() ? 1 : 0;
}

public int Native_CS2M_WaterFactorForLevel(Handle plugin, int numParams)
{
    return view_as<int>(CS2M_WaterFactorForLevel(GetNativeCell(1)));
}

/* ---- batch 2: the scalar group -------------------------------------------
 * Same shape as above: move values, change nothing.  Two things to get right.
 *
 * String IN-parameters are copied into a local buffer first.  A native cannot
 * hand a caller's string straight to a `const char[]` parameter, and picking a
 * buffer size smaller than the longest class name truncates silently -- 64 is
 * comfortably above every `weapon_*` name in the shipped table.
 *
 * `float duckSpeed = -1.0` keeps the default in the SOURCE function.  Repeating
 * -1.0 here would work today and drift the day the module changes it, so the
 * wrapper passes a sentinel only when the caller supplied fewer parameters --
 * GetNativeCell(4) on a 3-parameter call is not a safe substitute for "absent".
 * ------------------------------------------------------------------------ */

public int Native_CS2M_MoveApplyGlobal(Handle plugin, int numParams)
{
    return CS2M_MoveApplyGlobal() ? 1 : 0;
}

public int Native_CS2M_MoveReassertGlobal(Handle plugin, int numParams)
{
    CS2M_MoveReassertGlobal();
    return 0;
}

public int Native_CS2M_MoveLoadWeaponTable(Handle plugin, int numParams)
{
    return CS2M_MoveLoadWeaponTable() ? 1 : 0;
}

public int Native_CS2M_MoveWeaponSpeed(Handle plugin, int numParams)
{
    char cls[64];
    GetNativeString(1, cls, sizeof(cls));
    return view_as<int>(CS2M_MoveWeaponSpeed(cls));
}

public int Native_CS2M_MoveSetSpeedLicence(Handle plugin, int numParams)
{
    int client = GetNativeCell(1);
    float speed = view_as<float>(GetNativeCell(2));
    if (numParams >= 3)
    {
        CS2M_MoveSetSpeedLicence(client, speed, view_as<float>(GetNativeCell(3)));
        return 0;
    }
    /* Two-argument call: let the module's own default apply rather than
     * restating it here. */
    CS2M_MoveSetSpeedLicence(client, speed);
    return 0;
}

public int Native_CS2M_MoveCrouchSlideEnabled(Handle plugin, int numParams)
{
    return CS2M_MoveCrouchSlideEnabled() ? 1 : 0;
}

public int Native_CS2M_MoveCrouchSlideReady(Handle plugin, int numParams)
{
    return CS2M_MoveCrouchSlideReady() ? 1 : 0;
}

public int Native_CS2M_MoveCheckSlideReadiness(Handle plugin, int numParams)
{
    char where[64];
    GetNativeString(1, where, sizeof(where));
    CS2M_MoveCheckSlideReadiness(where);
    return 0;
}

public int Native_CS2M_MoveDuckSpeedEnabled(Handle plugin, int numParams)
{
    return CS2M_MoveDuckSpeedEnabled() ? 1 : 0;
}

public int Native_CS16_ShouldTakeOver(Handle plugin, int numParams)
{
    return CS16_ShouldTakeOver(GetNativeCell(1)) ? 1 : 0;
}

public int Native_CS16_ModelAvailable(Handle plugin, int numParams)
{
    return CS16_ModelAvailable() ? 1 : 0;
}

public int Native_CS16_ModelSwitch(Handle plugin, int numParams)
{
    int client  = GetNativeCell(1);
    int want    = GetNativeCell(2);
    bool persist = GetNativeCell(3) != 0 ? true : false;
    return CS16_ModelSwitch(client, want, persist) ? 1 : 0;
}

/* ---- batch 3: the two buffer-out natives (docs/53 section 7.6) -------------
 * Both write into a caller-owned buffer, so both need the same two rules, and
 * the second one is the one that bites:
 *
 *   1. the caller's maxlen may exceed the buffer WE own -- clamp before copying;
 *   2. a caller may legitimately ask for a buffer shorter than the text, so the
 *      copy must truncate and NUL-terminate rather than assume it fits.
 *
 * Rule 1 is not theoretical: the status line that consumes ModelSlideClientStatus
 * asks for 96 bytes, and a future caller asking for 512 would have read past this
 * side's stack for 416 bytes, silently, because SourcePawn cannot know how big
 * the source array was.
 * -------------------------------------------------------------------------- */

public int Native_CS16_ModelName(Handle plugin, int numParams)
{
    char buf[32];
    CS16_ModelName(GetNativeCell(1), buf, sizeof(buf));

    int maxlen = GetNativeCell(3);
    if (maxlen > view_as<int>(sizeof(buf)))
        maxlen = view_as<int>(sizeof(buf));

    SetNativeString(2, buf, maxlen);
    return 0;
}

public int Native_CS2M_MoveSlideClientStatus(Handle plugin, int numParams)
{
    char buf[96];
    CS2M_MoveSlideClientStatus(buf, sizeof(buf));

    int maxlen = GetNativeCell(2);
    if (maxlen > view_as<int>(sizeof(buf)))
        maxlen = view_as<int>(sizeof(buf));

    SetNativeString(1, buf, maxlen);
    return 0;
}

/* ---- batch 4: the state group (docs/53 section 7.10) ----------------------
 * Seven lines of sm_cs2u_status output used to be FORMATTED in the management
 * layer, which is why it read twelve movement globals across the boundary. They
 * are formatted here instead: the layer that owns the counters owns the
 * sentence. Acceptance is a byte-identical status line, so every format string
 * below is copied verbatim from cs2u_core.sp -- rewording one here would break
 * the contract docs/24 declares, and a reader comparing the two would not know
 * which copy is the truth.
 *
 * The reply helper is a deliberate duplicate of CS2U_Reply's body, not a new
 * convention: the prefix and the chat/console choice must stay identical while
 * the two functions live in different files.
 * ------------------------------------------------------------------------ */

/* The one counter the management layer still needs: the team-gate line mixes a
 * feel counter with this one, so that line stays in management and asks for the
 * number instead of for the whole paragraph. */
public int Native_CS2M_PrintStatus(Handle plugin, int numParams)
{
    CS2M_PrintStatus(GetNativeCell(1));
    return 0;
}

public int Native_CS16_ReloadWeaponTable(Handle plugin, int numParams)
{
    /* docs\56 phase 3b: the cs1.6 table is read once at boot, so a menu edit to
     * configs/cs16movement_weapons.cfg would otherwise need a map change or a plugin
     * reload. Returns 1 when the reload ran; it deliberately does NOT opine on
     * whether the file was good -- CS16_WeaponsLoad already logs WEAPON-TABLE
     * missing / loaded, and a second verdict here would be a second source of truth. */
    CS16_WeaponsLoad();
    return 1;
}

public int Native_CS16_PrintStatus(Handle plugin, int numParams)
{
    CS16_PrintStatus(GetNativeCell(1));
    return 0;
}

public int Native_CS2M_MoveSkipNotSurvivor(Handle plugin, int numParams)
{
    return CS2M_MoveSkipNotSurvivor();
}

/* The callback returns Action; the link declares `native int`, so the cell is
 * reinterpreted rather than converted (`view_as<int>`, not `int(...)` -- the
 * same rule the float-returning natives above follow). */
public int Native_CS2M_Cmd_SelfTest(Handle plugin, int numParams)
{
    return view_as<int>(CS2M_Cmd_SelfTest(GetNativeCell(1), GetNativeCell(2)));
}


public int Native_CS2M_CheckParamsReady(Handle plugin, int numParams)
{
    return CS2M_CheckParamsReady() ? 1 : 0;
}

public int Native_CS16_StateOf(Handle plugin, int numParams)
{
    return CS16_StateOf(GetNativeCell(1));
}

public int Native_CS16_ModelOf(Handle plugin, int numParams)
{
    return CS16_ModelOf(GetNativeCell(1));
}

/* Float travels through a by-reference cell here, so both directions of the
 * marshalling have to be right: read the string, write back the float bits, and
 * return a separate "found" answer.  Returning 0.0 for "absent" would be a lie --
 * 0.0 is a legal speed value. */
public int Native_CS2M_WeaponSpeedLookup(Handle plugin, int numParams)
{
    char cls[64];
    GetNativeString(1, cls, sizeof(cls));

    float speed = 0.0;
    if (!CS2M_WeaponSpeedLookup(cls, speed))
        return 0;

    SetNativeCellRef(2, view_as<int>(speed));
    return 1;
}

public int Native_CS2M_SetWeaponSpeed(Handle plugin, int numParams)
{
    char cls[64];
    GetNativeString(1, cls, sizeof(cls));

    float speed = view_as<float>(GetNativeCell(2));
    CS2M_SetWeaponSpeed(cls, speed);
    return 0;
}

/* --------------------------------------------------------------------------
 * Lifecycle.  This set is the package's whole callback surface, and it mirrors
 * cs2unified.sp's dispatch of the same name (verify pins the two against each
 * other, in both directions: a missing callback and an extra one both fail).
 * -------------------------------------------------------------------------- */

public void OnConfigsExecuted()
{
    CS2M_OnConfigsExecuted();
}

public void OnMapStart()
{
    CS16_OnMapStart();
}

public void OnGameFrame()
{
    CS16_OnGameFrame();
}

public void OnClientPutInServer(int client)
{
    CS2M_OnClientPutInServer(client);
    CS16_OnClientPutInServer(client);
}

public void OnClientDisconnect(int client)
{
    CS2M_OnClientDisconnect(client);
    CS16_OnClientDisconnect(client);
}

public void OnPluginEnd()
{
    /* P1-13 order kept from cs2unified.sp: the cs1.6 probes go first, they are
     * the ones most likely to fire while everything else is torn down. */
    CS16_ShutdownHooks();
    CS2M_OnPluginEnd();
}
