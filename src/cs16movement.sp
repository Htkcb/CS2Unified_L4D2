/**
 * cs16movement.sp -- CS 1.6 movement model, module entry.
 *
 * P1: ConVars, the per-SteamID model table and the switch command.
 * P2: per-tick physics behind CS16_PHYSICS_READY, the PostThink write path and
 *     the player_jump impulse.
 *
 * Contract reminders (docs/12 §2):
 *   * survivors only -- reuse CS2M_IsSurvivor, never a second predicate;
 *   * never write a global sv_* value;
 *   * cs2 is the default model, so an untouched server behaves exactly as it
 *     did before this module existed.
 */

#if defined _cs16movement_included
 #endinput
#endif
#define _cs16movement_included

void CS16_OnPluginStart()
{
    /* Off by default: the whole module is opt-in, even now that physics exists. */
    g_cvCS16Enable = CreateConVar("cs16movement_enable", "0",
        "Enable the CS 1.6 movement model. 0 (default) = the module never takes over a client, so 1.0.19 behaviour is untouched. Requires a per-player model choice (sm_cs2u_model cs16).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    HookConVarChange(g_cvCS16Enable, CS16_OnEnableChanged);

    g_cvCS16DefaultModel = CreateConVar("cs16movement_default_model", "1",
        "Model for clients with no explicit choice in configs/cs2unified/models.cfg: 0 = baseline (pure engine), 1 = cs2 (default, matches 1.0.19), 2 = cs1.6.",
        FCVAR_NOTIFY, true, 0.0, true, 2.0);

    /* P1-P15 of docs/13.  Numbers are the published GoldSrc/CS 1.6 values and
     * stay UNVERIFIED until measured against the reference client. */
    g_cvCS16Accel = CreateConVar("cs16movement_accelerate", "5.0",
        "Ground acceleration (CS 1.6 sv_accelerate). accelspeed = accelerate * dt * wishspeed.",
        FCVAR_NOTIFY, true, 0.0, true, 20.0);
    g_cvCS16AirAccel = CreateConVar("cs16movement_airaccelerate", "10.0",
        "Air acceleration (CS 1.6 sv_airaccelerate). The budget uses the uncapped wishspeed, like GoldSrc.",
        FCVAR_NOTIFY, true, 0.0, true, 100.0);
    g_cvCS16AirCap = CreateConVar("cs16movement_aircap", "30.0",
        "Air wish-speed cap inside AirAccelerate. 30 u/s is hard-coded in GoldSrc; exposed here only so a measurement can prove it is the thing that bites.",
        FCVAR_NOTIFY, true, 0.0, true, 100.0);
    g_cvCS16Friction = CreateConVar("cs16movement_friction", "4.0",
        "Ground friction (CS 1.6 sv_friction). drop = max(speed, stopspeed) * friction * dt.",
        FCVAR_NOTIFY, true, 0.0, true, 20.0);
    g_cvCS16StopSpeed = CreateConVar("cs16movement_stopspeed", "75.0",
        "Speed below which ground friction uses this value instead of the current speed (CS 1.6 sv_stopspeed; Half-Life shipped 100).",
        FCVAR_NOTIFY, true, 0.0, true, 500.0);
    g_cvCS16MaxVelocity = CreateConVar("cs16movement_maxvelocity", "2000.0",
        "Ceiling this module clamps a cs1.6 client's velocity to (CS 1.6 sv_maxvelocity). The global sv_maxvelocity is never written.",
        FCVAR_NOTIFY, true, 0.0, true, 8000.0);
    g_cvCS16JumpSpeed = CreateConVar("cs16movement_jumpspeed", "268.328",
        "DEPRECATED, and no longer the knob that moves the player: cs16movement_jump_impulse is. Kept because the player_jump write below is the probe that proves the engine overwrites it. UNVERIFIED AND CURRENTLY INERT: the write happens on player_jump, before the engine applies its own impulse, so the engine overwrites it in the same tick (measured: air phase starts at ~250, K4 long jump 153 u vs the 167.7 u this impulse predicts). The live path is the post detour on the engine's jump write (docs\\20 section 11, docs\\31 C-3). If this value and cs16movement_jump_impulse disagree, the startup log says so once.",
        FCVAR_NOTIFY, true, 0.0, true, 800.0);
    g_cvCS16DuckMult = CreateConVar("cs16movement_duckmult", "0.333",
        "Ducked speed multiplier (CS 1.6 crouch walk = 0.333 x weapon speed).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* Air wish speed (docs\35 §12): L4D2 sets FL_DUCKING on the very tick a
     * survivor jumps (measured 2026-12-10 from the per-tick trace: duck flips 0->1
     * exactly at the jump and stays 1 for the whole flight), so the model was
     * using the DUCK target as the air wish speed -- 83.25 instead of 250, which
     * cuts the GoldSrc air budget from 10*dt*250 to 10*dt*83.25 (39 -> 13 per
     * tick at 64 Hz).  CS 1.6 does not duck when it jumps, so inheriting the
     * engine artefact makes every air measurement 1/3 of the real gain.
     * 1 (default) = an airborne client uses the standing weapon speed as its air
     * wish speed; 0 = the old behaviour, kept so the cost can be measured. */
    g_cvCS16AirStanding = CreateConVar("cs16movement_air_standing", "1",
        "1 = a jumping client keeps the STANDING weapon speed as its air wish speed even though L4D2 flags it as ducking on the jump tick (CS 1.6 never duck-jumps). 0 = use the duck target in the air, which is what shipped before 2026-12-10 and mis-measures K1 by ~1/3.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* docs\61 P2: the duck-jump family needs the PLAYER's duck intent to reach
     * the air physics.  Default 0 keeps today's behaviour exactly (air target is
     * the standing weapon speed, which is what K1 was paired against); 1 lets a
     * real duck press lower the air wish speed, which is the precondition for a
     * count jump to mean anything here. */
    g_cvCS16AirDuck = CreateConVar("cs16movement_air_duck", "0",
        "0 = (default) an airborne client always keeps the STANDING weapon speed, ignoring duck (this is what K1 was paired against). 1 = use the player's real IN_DUCK intent for the air wish speed, so ducking in the air lowers the target the way a count jump expects.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* Half-duck release lift: CS 1.6 raises the hull when a duck is released
     * before it finishes, which is what produces the short float the CJ/MCJ
     * family is built on.  Off by default -- it moves the player's origin. */
    g_cvCS16DuckSlide = CreateConVar("cs16movement_duck_slide", "0",
        "1 = reproduce the CS 1.6 half-duck release: a duck released before it completes lifts the survivor up (hull trace, bounded) instead of doing nothing. 0 = off, the shipped behaviour.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* Banking the in-air counts is its own switch: with it off, an airborne
     * half-duck release does nothing at all (the behaviour before this version). */
    /* "Did the duck finish?" needs a MEASURED threshold, not m_bDucked: L4D2 sets
     * that bit long before the transition is over (measured 2026-12-11: a 55 ms tap
     * reported fully ducked, a 70 ms tap did not).  The progress counter
     * m_nDuckTimeMsecs is the honest signal, and this cvar makes the cut tunable
     * without a redeploy. */
    g_cvCS16DuckFullMs = CreateConVar("cs16movement_duck_full_ms", "400",
        "How long the duck key must have been HELD for the release to count as a finished duck (and therefore not a count jump). CS 1.6's duck transition is ~400 ms; lower it to make counts stricter.",
        FCVAR_NOTIFY, true, 0.0, true, 2000.0);
    g_cvCS16DuckAir = CreateConVar("cs16movement_duck_air", "0",
        "1 = a half-duck released WHILE AIRBORNE is banked and paid at the next takeoff (up to 8 counts, each worth cs16movement_duck_lift of height). 0 = airborne releases do nothing.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16DuckLift = CreateConVar("cs16movement_duck_lift", "18.0",
        "Maximum lift in units for cs16movement_duck_slide (CS 1.6 tries up to 18 u when it un-ducks). Bounded by a hull trace: a blocked release lifts less.",
        FCVAR_NOTIFY, true, 0.0, true, 18.0);
    g_cvCS16Weapons = CreateConVar("cs16movement_weapons_enable", "1",
        "1 = use the cs1.6 weapon speed table for the base speed; 0 = keep the engine's current m_flMaxspeed as the base. The table itself arrives in step 4 P3.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* 320 = CS 1.6 sv_maxspeed.  Deliberately a per-player m_flMaxspeed write:
     * a global sv_maxspeed of 320 would clamp the Charger's 500 charge. */
    /* docs\81 section 12: CS 1.6 prestrafe.  The engine clamps the player to the
     * licence, so a model that gains speed by strafing (W+A + turning) tops out at
     * the run target and the gain is thrown away -- measured 2026-12-13: model
     * 271.8, world 250.0.  With this on, the licence becomes engine_cap while the
     * player is strafing on the ground (wish more than 15 degrees off the velocity),
     * and stays the run target when running straight, so the straight-line
     * delivery that was just verified (250 / 230) is untouched. */
    g_cvCS16PrestrafeCap = CreateConVar("cs16movement_prestrafe_cap", "0",
        "docs 81 section 12: 1 = state the per-player engine cap as the licence while the player is STRAFING on the ground (wish >15 deg off the velocity), so the CS 1.6 prestrafe gain survives the engine clamp; 0 = always state the weapon run speed (shipped). Straight running is unaffected either way.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* docs\81 §15: how much height the ENGINE's own un-crouch is assumed to give
     * back when a half-duck is released.  GoldSrc: 17.2 u (that is why the shipped
     * displacement pop only paid the difference).  L4D2: 0 -- its un-crouch does not
     * move the origin, so the pop must pay the whole height or it delivers nothing. */
    g_cvCS16PopNative = CreateConVar("cs16movement_pop_native", "0.0",
        "docs 81 section 15: height (u) credited to the engine's un-crouch when the half-duck is released. GoldSrc 17.2; L4D2 0 (its un-crouch does not lift the origin, which is why modes 0/2 used to deliver ~0.9 u). Only used by the displacement modes (0 and 2).",
        FCVAR_NOTIFY, true, 0.0, true, 40.0);

    g_cvCS16EngineCap = CreateConVar("cs16movement_engine_cap", "1000.0",
        "Per-player m_flMaxspeed ceiling for a cs1.6 client, so speed can exceed the weapon speed (prestrafe). 320 = CS 1.6 sv_maxspeed. This is written to the player's m_flMaxspeed only -- no global sv_maxspeed is ever touched, so infected and the Charger charge (500) are unaffected. 0 = write the weapon speed itself.",
        FCVAR_NOTIFY, true, 0.0, true, 2000.0);

    /* P6: CS 1.6 multiplies ground friction near a ledge (sv_edgefriction 2).
     * 1.0 = off, which is also what a client on the cs2 model always sees. */
    g_cvCS16EdgeFriction = CreateConVar("cs16movement_edgefriction", "2.0",
        "Edge friction multiplier (CS 1.6 sv_edgefriction, P6). Ground friction is multiplied by this while the player is on the ground and about to walk off a ledge. 1.0 disables it. The multiplier itself is measured (K8, 2026-12-08: realised 2.00 vs the 2.0 reference); the edge TRIGGER is still this module's approximation of CS 1.6's test, not a port of it.",
        FCVAR_NOTIFY, true, 1.0, true, 4.0);

    /* K4: CS 1.6 leaves the ground at sqrt(2*800*45) = 268.328156 u/s, while
     * L4D2 computes sqrt(57.0*1600.0) = 301.98 inside its own move and rewrites
     * m_vecVelocity[2] there, so a PostThink or runcmd write never survives
     * (measured 2026-12-02, docs\20 §7).  The value is therefore applied by a
     * post detour on the function that writes it (docs\20 §11); 0 = leave the
     * engine impulse alone, which is also what a cs2 client always sees. */
    /* player-release 1.0.84: default is the L4D2/CS2 stock impulse 301.993 (height 57u),
     * not the CS 1.6 value 268.328156 (45u): the cs1.6 source/page is gone here and
     * duck-pop only borrows the cs16 layer.  The same cvar is the live jump-height
     * knob on a listen host; changing it re-applies the height immediately. */
    g_cvCS16JumpImpulse = CreateConVar("cs16movement_jump_impulse", "301.993",
        "Jump height impulse, u/s: height = v^2/1600. 301.993 = 57u (L4D2/CS2 stock); 268.328156 = 45u (CS 1.6). Applied live on a listen host via the jump-height constant; 0 = leave the engine alone.",
        FCVAR_NOTIFY, true, 0.0, true, 500.0);
    HookConVarChange(g_cvCS16JumpImpulse, CS16_OnJumpImpulseChanged);

    /* Measurement knob (docs\31 C-1): per-second engine friction this module
     * pre-compensates. 0 = off. Deliberately NOT in the managed parameter table
     * (managed_params stays 52) because it is a probe, not a feature: reach it
     * with sm_cvar until the right value is known. */
    g_cvCS16EngineFriction = CreateConVar("cs16movement_engine_friction", "0.0",
        "MEASUREMENT KNOB (docs\\31 C-1): per-second engine friction this module pre-compensates by writing v/(1-f*dt). 0 = off. Not a user parameter -- sm_cvar only.",
        FCVAR_NOTIFY, true, 0.0, true, 20.0);

    CS16_ModelLoadAll();
    CS16_WeaponsLoad();
    /* Experimental delivery of the modelled velocity into CMoveData (docs\31
     * §8.7d).  0 = off: PostThink still writes the entity prop and the player
     * still moves at the engine's speed. */
    g_cvCS16VelHook = CreateConVar("cs16movement_vel_hook", "0",
        "EXPERIMENT (docs\\31 section 8.7e): 1 = a pre-hook on CGameMovement::FullWalkMove (0x100F9680, the entry the movement runs from) rewrites CMoveData+0x40/44/48 with this module's velocity every tick, because +0x40 is the field the engine actually integrates. 0 = shipped behaviour (entity prop only).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* Delivery servo (docs\31 §8.7f).  The engine applies its own friction and
     * acceleration to what the hook writes, inside the same tick, so a straight
     * write lands short (measured 2026-12-09: write 60 -> 73.5 u/s, write 250 ->
     * 222.5).  Inverting that transform analytically would mean reproducing
     * sv_friction/sv_accelerate/wishspeed/maxspeed exactly; instead the write is
     * scaled by a gain learned from the OUTCOME -- the per-tick displacement --
     * one tick later.  Default off: it is a measurement instrument, not shipped
     * behaviour, and a straight write is still what happens with servo 0. */



    /* P-B (docs\66 §5.1): the CS 1.6 double duck, built on the measured fact
     * that the engine honours a server-injected jump button and the detour owns
     * the impulse.  Off by default: it changes what a crouch tap does, which is
     * a behaviour change, not an instrument. */
    g_cvCS16DuckPop = CreateConVar("cs16movement_duck_pop", "0",
        "P-B of docs\\66: 1 = a ground half-duck release pops the player up by cs16movement_duck_pop_h units WITHOUT opening a jump record (a server-injected IN_JUMP delivered through the jump detour, which is the only vertical write this engine consumes). 0 = shipped behaviour. This is the CS 1.6 double duck as the engine allows it: the takeoff still goes through the jump function, but its impulse is sqrt(2gh) and our own jump telemetry stays silent.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16DuckPopAuto = CreateConVar("cs16movement_duck_pop_auto", "0",
        "AUTO-POP (docs\\66 §5.7): 1 = on the tick a cs1.6 client lands, inject the pop jump from the server instead of waiting for a crouch edge. This is what makes a count-jump chain keep its speed: a client script cannot press on the landing tick (70 ms of crouch edge plus round-trip is ground time, and friction eats the gain). Off by default -- it presses a jump button for the player. Requires cs16movement_duck_pop 1.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    /* HOLD-AUTO-POP (docs\\71): the same landing-tick pop, but ASKED FOR by the player
     * who gets it.  pop_auto above presses for everyone on every landing, which is why
     * it stayed a bench primitive; this one only fires when THAT client's duck key is
     * down at the landing tick and is still down one command later.  One cvar whose
     * effect is per-player -- the "personal" half of the local-assists page. */
    g_cvCS16DuckPopHold = CreateConVar("cs16movement_duck_pop_hold", "0",
        "HOLD-AUTO-POP (docs\\71, the owner's docs\\65 §6.4b form): 1 = if a cs1.6 client is HOLDING its own duck key when it lands, the server delivers the landing-tick pop for it; releasing the key (at any point before the next command) cancels it. Per-player by construction: nothing happens to a client that is not holding duck. Requires cs16movement_duck_pop 1, and it is the managed switch behind the local-assists page's 个人/personal row. 0 = off (shipped).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* docs\71 §A: the auto-bhop pair, in the two scopes the local-assists page
     * names.  "hold" = the player's own jump key is the permission slip; "auto" =
     * the server does it for everyone.  Both default 0 and both need the cs1.6
     * model, because the whole point is the cs1.6 air speed the chain keeps. */
    g_cvCS16BhopHold = CreateConVar("cs16movement_bhop_hold", "0",
        "HOLD-JUMP AUTO BHOP, personal form (docs\\71): 1 = when a cs1.6 client LANDS while holding its own IN_JUMP, the server delivers the jump on the landing command, so the chain continues without the release-press the engine normally wants. Only for the client holding the key -- nothing happens to anyone else. 0 = off (shipped).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16BhopAuto = CreateConVar("cs16movement_bhop_auto", "0",
        "HOLD-JUMP AUTO BHOP, server-wide form (docs\\71): 1 = every cs1.6 client gets the landing-command jump with no key held. This is the same behaviour as cs16movement_bhop_hold without the personal gate; use it only when the server is meant to be an assist server. 0 = off (shipped).",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    g_cvCS16JumpBuffer = CreateConVar("cs16movement_jump_buffer", "8",
        "JUMP BUFFER (docs\\66 §5.9, difficulty knob for chain jumping): how many ticks an in-air jump press is remembered, and then delivered on the first grounded command inside that window. 0 = engine default, where the press must land exactly on the grounded command and one tick early is simply discarded. 8 ticks is ~125 ms at 64 Hz, 16 is ~250 ms, 32 is ~500 ms. Edge-triggered (holding the key does not re-arm it), and ground friction is skipped on the delivered tick. This softens the LANDING side of the timing; a coyote window would be the other direction.",
        FCVAR_NOTIFY, true, 0.0, true, 32.0);

    g_cvCS16DuckPopMode = CreateConVar("cs16movement_duck_pop_mode", "0",
        "Which duck pop to deliver: 0 = displacement, acceptance baseline (the engine's un-crouch lifts ~17 u, the impulse pays the difference, total 18 u, airtime ~0.25 s, landing friction untouched). 1 = velocity, long-window variant (the impulse pays the whole height, total ~37 u, airtime ~0.52 s; the landing tick skips friction). 2 = CS 1.6 shape (same 18 u displacement lift as mode 0, but the landing tick of a pop is friction-free like mode 1, so a run of pops keeps its speed the way a CS 1.6 count jump does; docs\77). MANAGED: the duck-pop section of the cs2 movement menu switches this.",
        FCVAR_NOTIFY, true, 0.0, true, 2.0);

    g_cvCS16DuckPopH = CreateConVar("cs16movement_duck_pop_h", "18.0",
        "Height in units one duck pop asks for. 18 = CS 1.6 double duck (docs\\62 §1.1); its second in-air duck is 36.",
        FCVAR_NOTIFY, true, 0.0, true, 200.0);

    /* P-C (docs\66 §5.3): the in-air second duck.  Off by default; the whole
     * question is whether a hull change while airborne moves the apex at all. */
    g_cvCS16DuckPopAir = CreateConVar("cs16movement_duck_pop_air", "0",
        "P-C of docs\\66: 1 = after a pop, press IN_DUCK for cs16movement_duck_pop_air_ticks commands while airborne, i.e. CS 1.6's 'crouch again in the air' (18 u -> 36). 0 = off. What this measures is whether a hull change in the air lifts the player at all; a takeoff cannot happen there, the engine refuses it.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16DuckPopAirTicks = CreateConVar("cs16movement_duck_pop_air_ticks", "4",
        "How many commands the in-air duck of cs16movement_duck_pop_air is held for (1..32). Only read when that cvar is 1.",
        FCVAR_NOTIFY, true, 1.0, true, 32.0);



    /* The CJ/DCJ/MCJ vocabulary is a COUNT, so the window that decides whether a
     * pop still belongs to this takeoff is a first-class number, not a constant
     * buried in the code.  2 s covers a CJ's ground pops plus the airstrafe that
     * follows a single pop; anything longer is a different approach. */
    g_cvCS16DuckCountWindow = CreateConVar("cs16movement_duck_count_window", "2.0",
        "Seconds within which a ground duck pop still counts toward the next takeoff's ducks (CJ / DCJ / MCJ). 0 = never expire the run (bench only: a long walk would then carry pops into an unrelated jump).",
        FCVAR_NOTIFY, true, 0.0, true, 60.0);


    /* docs\72: the listen-server escape hatch.  Off by default so a client-hosted game
     * cannot be killed by a detour whose return address does not resolve on that build;
     * 1 = run the same install ladder the dedicated server runs. */
    g_cvCS16ListenDetours = CreateConVar("cs16movement_listen_detours", "0",
        "docs\\72: 1 = try the cs16 jump-impulse POST detour on a non-dedicated (listen / local) server as well. Default 0 because that hook cannot exist there: DHooks accepts both return shapes and still dies at the first call ('Failed to find return address of original function'), i.e. the client build's jump function is not post-hookable. Every PRE hook (SetupMove / FullWalkMove / Friction / CheckParameters) is installed on all hosts regardless -- this cvar only governs the one post hook. Dedicated servers ignore it.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);



    /* docs\72: the detour install must survive BOTH hosts.
     *
     * Measured 2026-12-12 21:14:36 / 21:36:02 on the owner's own client (listen server,
     * same plugin set installed locally): pressing SPACE killed the game process and the
     * SM log said "[DHOOKS] FATAL: Failed to find return address of original function."
     * -- the client build's jump function epilogue does not match the declared return
     * type, so the post-hook trampoline cannot be built and the call lands on 0x0
     * (client dump: 0xC0000005, execute at address 0).
     *
     * The fix is NOT "disable cs16 on a listen server" (that leaves a client-hosted game
     * without the model the owner actually wants).  It is a ladder: try the declared
     * shape, and if DHooks refuses, try the other plausible one; if every variant fails,
     * skip the hook and say so -- a plugin must never take the process down because a
     * signature did not fit.
     *
     * `cs16movement_listen_detours` exists for exactly one reason: on a listen server the
     * safe default is "off", so a first local launch cannot crash while we find the shape
     * that fits.  Set it to 1 to let the ladder run on a client-hosted game. */
    /* Measured on the owner's client twice (docs\72 §六):
     *   21:46:36  jump_impulse: post detour installed (return type primary)   <- enable said OK
     *   21:47:55  [DHOOKS] FATAL: Failed to find return address ...            <- first SPACE
     * i.e. BOTH return shapes are accepted by DHookEnableDetour and BOTH die at the first
     * call: the client build's jump function does not end in a plain `ret N` DHooks can
     * post-hook (tail call / shared epilogue).  That is a structural limit of a POST hook
     * there, not a wrong argument -- no third variant is worth another crash.
     *
     * So the split is by HOOK KIND, not by "client vs server":
     *   - PRE hooks (SetupMove / FullWalkMove / Friction pre) need no return address and
     *     are installed on every host, exactly like a dedicated server.
     *   - The jump IMPULSE post-hook is the one thing that cannot exist on a listen host.
     *     `cs16movement_listen_detours 1` still lets an operator try it (diagnostic), but
     *     the shipped default is 0 there: everything else stays at parity. */
    g_bCS16Dedicated = IsDedicatedServer();
    bool dedicated = g_bCS16Dedicated;
    bool allowJumpPost = dedicated || (g_cvCS16ListenDetours != null && GetConVarBool(g_cvCS16ListenDetours));

    /* Pre hooks first: these are the parity half, and they are safe on any host. */
    CS16_VelHookSetup();

    if (allowJumpPost)
        CS16_JumpHookSetup();
    else
    {
        /* docs\72 §八: the post hook is impossible here, so deliver the SAME impulse by
         * writing the engine's jump-height constant -- server-side only, no extension, no
         * client DLL, works under -insecure. */
        LogMessage("jump_impulse: listen host -- post detour NOT installed (jump function not post-hookable); falling back to the jump-height constant");
        CS16_JumpHeightApply(true);
    }

    RegAdminCmd("sm_cs2u_model", CS16_Cmd_Model, ADMFLAG_GENERIC,
                "Show or set a player's movement model: sm_cs2u_model <baseline|cs2|cs16> [#userid]. Own client by default; ROOT may name a target. The choice is stored per SteamID in configs/cs2unified/models.cfg.");
    HookEvent("player_jump", CS16_Event_PlayerJump, EventHookMode_Post);
    /* 1.0.23: a respawn must not inherit the horizontal velocity the PostThink
     * path cached before the player died (see CS16_ClearLastVelocity).  Relying
     * on the takeover-gate branch alone would depend on PostThink still firing
     * while dead; the spawn event is unconditional.
     *
     * 1.0.25: this used to be EventHookMode_PostNoCopy.  PostNoCopy passes a
     * raw event that is not guaranteed to carry data (SourceMod's own docs: the
     * event copy is skipped), and a fake client spawned with sb_add delivered
     * handle 0 -- GetEventInt then threw "Invalid game event handle 0" twice
     * per sb_add (measured 2026-12-06, tests/results/diag2).  The exception
     * aborted the callback, so ClearLastVelocity never ran for exactly the
     * spawns a test bed produces.  player_spawn fires once per spawn, so the
     * event copy costs nothing. */
    HookEvent("player_spawn", CS16_Event_PlayerSpawn, EventHookMode_Post);
}

/* 1.0.23: respawn / first spawn.  Only the "what we wrote last tick" cache is
 * dropped, so the KZ/K1 telemetry of the run that just ended stays readable
 * until the next jump. */
public void CS16_Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event, "userid"));
    if (client <= 0)
        return;
    CS16_ClearLastVelocity(client);
    /* 1.0.75 (player-release): a respawn must not inherit a half-finished bhop
     * pair or a stale "was airborne" for the cs2-model path either. */
    CS16_BhopAssistReset(client);
}


/* Measurement read-out: the server is the only place a speed can be read
 * without trusting the client's HUD, and it is what K1/K9 are judged on. */






/* ---- test-bed anchor ------------------------------------------------------ */

/* Resolve a target argument for the measurement commands.
 *
 * FindTarget() alone is what broke the K4 round: it is a stock with the
 * signature (client, target, nobots, immunity), and the call sites passed
 * nobots=true, so on a bot-only test bed '#<userid>' answered "No matching
 * client" (HANDOVER §37.11).  The two unambiguous forms are parsed here first;
 * only a name falls through to FindTarget(). */
int CS16_ResolvePlayer(int client, const char[] who)
{
    if (who[0] == '\0')
        return -1;

    if (who[0] == '#')
    {
        int uid = StringToInt(who[1]);
        int c = (uid > 0) ? GetClientOfUserId(uid) : 0;
        return (c > 0 && IsClientInGame(c)) ? c : -1;
    }

    bool allDigits = true;
    for (int i = 0; who[i] != '\0'; i++)
    {
        if (who[i] < '0' || who[i] > '9')
        {
            allDigits = false;
            break;
        }
    }
    if (allDigits)
    {
        int idx = StringToInt(who);
        return (idx > 0 && idx <= MaxClients && IsClientInGame(idx)) ? idx : -1;
    }

    /* nobots=false on purpose: a measurement bed is often all bots, and a bot
     * that is not skipped can still be measured. */
    return FindTarget(client, who, false, false);
}











/* classname -> cs1.6 weapon speed.  Keys are L4D2 classnames (GetClientWeapon), * values are the cs1.6 numbers from docs/13 P12 and stay UNVERIFIED. */
void CS16_WeaponsInit()
{
    if (g_hCS16Weapons == null)
        g_hCS16Weapons = new StringMap();
}

void CS16_WeaponsLoad()
{
    CS16_WeaponsInit();
    g_hCS16Weapons.Clear();

    char path[PLATFORM_MAX_PATH];
    BuildPath(Path_SM, path, sizeof(path), CS16_WEAPONS_PATH);

    if (!FileExists(path))
    {
        PrintToServer("%s CS16-WEAPONS absent (%s); weapon speed falls back to the engine cap",
                      CS2U_PREFIX, path);
        return;
    }

    KeyValues kv = new KeyValues("Weapons");
    if (!kv.ImportFromFile(path))
    {
        PrintToServer("%s CS16-WEAPONS-BAD %s (ignored, engine cap in use)", CS2U_PREFIX, path);
        delete kv;
        return;
    }

    int loaded = 0;
    if (kv.GotoFirstSubKey(false))
    {
        do
        {
            char cls[64];
            char val[16];
            kv.GetSectionName(cls, sizeof(cls));
            kv.GetString(NULL_STRING, val, sizeof(val));

            float speed = StringToFloat(val);
            if (speed > 1.0)
            {
                g_hCS16Weapons.SetValue(cls, speed);
                loaded++;
            }
        }
        while (kv.GotoNextKey(false));
    }
    delete kv;

    PrintToServer("%s CS16-WEAPONS loaded=%d path=%s", CS2U_PREFIX, loaded, path);
}

/* A map change reloads the engine's movement state, so re-hydrate everyone
 * instead of trusting the values cached before the level transition. */
void CS16_OnMapStart()
{
    CS16_WeaponsLoad();
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i))
        {
            CS16_ModelHydrate(i);
            /* 1.0.23: a changelevel keeps connected clients but re-spawns them,
             * so the horizontal velocity cached from the previous level must go
             * -- the PostThink path would otherwise write it back onto the new
             * spawn (see CS16_ClearLastVelocity).  The model/measurement state
             * survives on purpose: the run continues across the level. */
            CS16_ClearLastVelocity(i);
            /* A plugin reload re-runs OnMapStart but not OnClientPutInServer,
             * so re-arm the write path or an already-connected client would
             * never be measured again. */
            SDKUnhook(i, SDKHook_PostThink, CS16_OnPostThink);
            SDKHook(i, SDKHook_PostThink, CS16_OnPostThink);
            g_iCS16PlayerAddr[i] = view_as<int>(GetEntityAddress(i));
        }
    }
}

void CS16_OnClientPutInServer(int client)
{
    CS16_ModelHydrate(client);
    CS16_PhysicsReset(client);
    /* P1-4: cache the pointer once, so the movement hooks never scan for it. */
    g_iCS16PlayerAddr[client] = view_as<int>(GetEntityAddress(client));
    SDKHook(client, SDKHook_PostThink, CS16_OnPostThink);
}

void CS16_OnClientDisconnect(int client)
{
    SDKUnhook(client, SDKHook_PostThink, CS16_OnPostThink);
    g_iCS16PlayerAddr[client] = 0;
    CS16_PhysicsReset(client);
    g_eCS16Model[client] = CS16_MODEL_CS2;
    g_bCS16Explicit[client] = false;
    g_iCS16State[client] = CS16_STATE_IDLE;
}

/* ---- jump height constant: the listen-host fallback (docs\72 §八, docs\73) ----
 *
 * WHY THIS EXISTS: on a client-hosted (listen) server the jump IMPULSE post-hook cannot be
 * installed -- DHooks accepts both return shapes and dies at the first call (21:14 / 21:47
 * on 2026-12-12), and every other vertical write is erased (docs\66 P-A).  So on that host
 * the impulse is delivered the way a trainer does it: the engine computes
 * sqrt(2 * g * 57.0) from ONE double, and SourceMod can write that double directly --
 * GameConfGetAddress resolves the Addresses entry below and LoadFromAddress/StoreToAddress
 * do the rest.  No extra extension, no client DLL, works under -insecure like the rest.
 *
 * Height = v^2 / (2g), g = 800:  268.328 -> 45.00,  262.07 -> 42.93,  engine 57.00 -> 302.
 *
 * ADDRESSING (docs\73 stage 1, obstacle C of docs\72 §九): GameConfGetAddress reads the
 * gamedata *Addresses* section only.  Calling it with the bare signature name is why this
 * path logged "signature CS16_JumpImpulse did not resolve on this build" on 2026-12-12
 * 22:02 / 22:13 while DHooks kept resolving the same bytes for its detour.  The entry
 * `CS16_JumpImpulse_Addr` exists for that call now.
 *
 * BYTE ORDER (fixed 2026-12-12 from a static scan of BOTH builds): the double is
 * little-endian -- the LOW word sits at +0, the sign/exponent/top-mantissa word at +4.
 * Client `left4dead2\bin\server.dll`: the 25-byte prologue matches exactly once, VA
 * 0x102D6190, `DD 05` at +0x54 -> VA 0x1068D7F0 holding `00 00 00 00 00 80 4C 40` = 57.0.
 * The first version compared the word at +0 against 0x404C8000 and stored the pair in that
 * same swapped order, i.e. it could never recognise 57.0 and would have written a denormal.
 * Nothing was ever written with it (the signature never resolved), but both halves had to be
 * fixed together.
 *
 * FAIL-CLOSED: the Addresses entry must resolve, the `DD 05 imm32` (fld qword [abs]) load
 * must be found inside the function, and the double there must decode into [32,64) before
 * anything is written.  Outside that band nothing is written and the log says so. */
Address g_aJumpHConst = Address_Null;
bool    g_bJumpHPatched = false;

/* docs\73 stage 4 -- the one-tick pop window (see CS16_PopConstArm). */
float   g_fJumpHSteady      = 0.0;   /* the height CS16_JumpHeightApply(true) wrote */
bool    g_bJumpHPopArmed    = false;
int     g_iJumpHPopBackTick = -1;
int     g_iJumpHPopArmWall  = 0;    /* wall clock, because the tick clock can stop */

/* The engine's own jump height, and therefore what a restore writes.  It is a property of
 * the build (57.0 -> 302 u/s), not of whatever happened to be in that double when this
 * plugin loaded: a previous unload that predates the teardown below, or a second plugin
 * doing the same thing, would otherwise be frozen in place forever as the "original". */
#define CS16_JUMP_HEIGHT_STOCK 57.0

/* Encode a height into the two int32 halves of its IEEE-754 double: GENERAL normal
 * doubles, not just the [32,64) band the identity check uses.  The pop window (docs\73
 * stage 4) has to write heights like 0.8 and 37, so a hardcoded 0x404 exponent (2^5) is
 * not enough -- it silently rounded every value into [32,64).
 *
 * NO 2^32 LITERAL: `fr * 4294967296.0` is how the first version wrote the low word, and
 * 2^32 does not survive a SourcePawn float literal slot -- the live run on 2026-12-12
 * 22:23:24 read the stock 57.0 as `NaN` (float(0) * inf).  2^32 also does not fit a
 * signed cell, so the low word is assembled from two 16-bit halves. */
void CS16_JumpHeightEncode(float height, int &hiWord, int &loWord)
{
    hiWord = 0;
    loWord = 0;

    if (!(height > 0.0))
        return;                                 /* +0.0 is the all-zero pattern */

    /* Normalise into [1,2) and keep the exponent aside. */
    int   e = 0;
    float m = height;
    while (m >= 2.0) { m /= 2.0; e++; }
    while (m < 1.0)  { m *= 2.0; e--; }

    int expField = 1023 + e;
    if (expField <= 0 || expField >= 0x7FF)
        return;                                 /* subnormal / overflow: refuse */

    float f20 = (m - 1.0) * 1048576.0;          /* 20 mantissa bits */
    int   hiP = RoundToFloor(f20);
    float r   = f20 - float(hiP);
    int   lo16 = RoundToFloor(r * 65536.0);
    int   lo32 = RoundToNearest((r * 65536.0 - float(lo16)) * 65536.0);

    if (lo32 >= 65536)                          /* the rounding carried out of the half */
    {
        lo32 = 0;
        lo16++;
    }
    if (lo16 >= 65536)
    {
        lo16 = 0;
        hiP++;
    }
    if (hiP >= 1048576)                         /* the carry went into the exponent */
    {
        hiP = 0;
        expField++;
        if (expField >= 0x7FF)
            return;
    }

    loWord = (lo16 << 16) | lo32;
    hiWord = (expField << 20) | hiP;            /* sign 0 */
}

/* Decode the two halves back into a height, or 0.0 when they are not a positive normal
 * double at all.  That is the identity test the scan uses -- the caller then checks the
 * [32,64) band, because the engine's jump height is 57.0 and anything else inside the
 * band is accepted too (a height this plugin already patched must stay findable).
 *
 * The mantissa is folded into ONE 31-bit integer and divided by 2^31, so no intermediate
 * ever needs 2^32 (see the encode comment). */
float CS16_JumpHeightDecode(int hiWord, int loWord)
{
    if (hiWord < 0)                             /* sign bit set */
        return 0.0;

    int expField = (hiWord >>> 20) & 0x7FF;
    if (expField == 0 || expField == 0x7FF)     /* zero / denormal / inf / NaN */
        return 0.0;

    int e = expField - 1023;
    if (e < -30 || e > 30)
        return 0.0;

    int mant = ((hiWord & 0x000FFFFF) << 11) | ((loWord >>> 21) & 0x7FF);
    float m  = 1.0 + float(mant >>> 1) * (1.0 / 1073741824.0);   /* mant / 2^31 */

    for (int i = 0; i < e; i++)
        m *= 2.0;
    for (int i = 0; i > e; i--)
        m /= 2.0;

    return m;
}

void CS16_JumpHeightWrite(float height)
{
    int hi, lo;
    CS16_JumpHeightEncode(height, hi, lo);

    StoreToAddress(g_aJumpHConst, lo, NumberType_Int32);
    StoreToAddress(g_aJumpHConst + view_as<Address>(4), hi, NumberType_Int32);
}

/* Scan the jump function for `DD 05 <abs32>` (fld qword [abs32]) whose target decodes into
 * the [32,64) band.  Address_Null when there is none; on success `live` carries the value
 * found, so the caller can log what it is about to overwrite.  The Int8 reads are masked
 * because an unsigned-byte read is not something to bet a fail-closed check on. */
Address CS16_JumpHeightFindConstant(Address fn, float &live)
{
    live = 0.0;

    for (int off = 0; off < 0x300; off++)
    {
        if ((LoadFromAddress(fn + view_as<Address>(off), NumberType_Int8) & 0xFF) != 0xDD)
            continue;
        if ((LoadFromAddress(fn + view_as<Address>(off + 1), NumberType_Int8) & 0xFF) != 0x05)
            continue;

        Address target = view_as<Address>(LoadFromAddress(fn + view_as<Address>(off + 2), NumberType_Int32));
        if (target == Address_Null)
            continue;

        int lo = LoadFromAddress(target, NumberType_Int32);
        int hi = LoadFromAddress(target + view_as<Address>(4), NumberType_Int32);
        float v = CS16_JumpHeightDecode(hi, lo);
        /* !(in band) rather than (out of band): NaN compares false with everything, so the
         * "or" form lets a NaN through -- which is what the first live run did (it logged
         * "= NaN (not the stock value)" and wrote 45.0 on the strength of it).  The band is
         * the entire safety property, so it has to reject NaN by construction. */
        if (!(v >= 32.0 && v < 64.0))
        {
            LogMessage("jump_const: candidate at %x reads hi=%x lo=%x -> %.3f, outside [32,64); skipped",
                       view_as<int>(target), hi, lo, v);
            continue;
        }

        live = v;
        return target;
    }

    return Address_Null;
}

bool CS16_JumpHeightResolve()
{
    if (g_aJumpHConst != Address_Null)
        return true;

    Handle conf = LoadGameConfigFile("cs16movement");
    if (conf == null)
    {
        LogMessage("jump_const: gamedata cs16movement.txt missing");
        return false;
    }

    /* Addresses first (docs\73 stage 1).  The bare signature name stays as a fallback only
     * so a future SourceMod that grows a Signatures fallback keeps working -- today it
     * resolves nothing, which is exactly the bug this stage exists to close. */
    Address fn = GameConfGetAddress(conf, "CS16_JumpImpulse_Addr");
    if (fn == Address_Null)
        fn = GameConfGetAddress(conf, "CS16_JumpImpulse");
    CloseHandle(conf);

    if (fn == Address_Null)
    {
        LogMessage("jump_const: gamedata Addresses entry CS16_JumpImpulse_Addr did not resolve on this build");
        return false;
    }

    float live = 0.0;
    Address target = CS16_JumpHeightFindConstant(fn, live);
    if (target == Address_Null)
    {
        LogMessage("jump_const: no `fld qword [abs]` in [32,64) inside the jump function at %x",
                   view_as<int>(fn));
        return false;
    }

    g_aJumpHConst = target;
    LogMessage("jump_const: jump function at %x, height constant at %x = %.3f (%s) -- writable fallback ready",
               view_as<int>(fn), view_as<int>(target), live,
               (live == 57.0) ? "engine default" : "not the stock value");
    return true;
}

/* docs\80: the listen-host fallback writes a PROCESS-GLOBAL double (the engine's jump
 * height).  It used to be restored only on plugin unload, so switching the movement
 * source back to cs2/baseline left the engine jumping at the cs1.6 height -- measured
 * by the owner: "切换移动源的时候跳跃高度好像不会改变".  The enable cvar is what the
 * movement source writes, so its change is the one event that has to re-sync. */
public void CS16_OnEnableChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (g_bCS16Dedicated)
        return;                       /* dedicated uses the post detour, not the constant */

    bool on = (StringToInt(newValue) != 0);
    CS16_JumpHeightApply(on);
}

/* player-release 1.0.84: the jump height must be adjustable while the server runs.
 * This cvar is the height knob (height = v^2/1600); a change writes it to the
 * engine's listen-host constant at once, regardless of the cs16 enable bit, so a
 * player can raise it for a railing without switching movement sources. */
public void CS16_OnJumpImpulseChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
    if (g_bCS16Dedicated)
        return;
    CS16_JumpHeightApply(true);
}

void CS16_JumpHeightApply(bool on)
{
    if (!on)
    {
        if (g_bJumpHPatched && g_aJumpHConst != Address_Null)
        {
            g_fJumpHSteady = CS16_JUMP_HEIGHT_STOCK;
            g_bJumpHPopArmed = false;
            g_iJumpHPopBackTick = -1;
            g_iJumpHPopArmWall = 0;
            CS16_JumpHeightWrite(CS16_JUMP_HEIGHT_STOCK);
            g_bJumpHPatched = false;
            LogMessage("jump_const: restored %.3f (engine jump height)", CS16_JUMP_HEIGHT_STOCK);
        }
        return;
    }

    if (!CS16_JumpHeightResolve())
        return;

    float v = (g_cvCS16JumpImpulse != null) ? GetConVarFloat(g_cvCS16JumpImpulse) : 301.993;
    if (!(v >= 1.0))
    {
        /* 0 = leave the engine stock (the documented meaning of the cvar). */
        if (g_bJumpHPatched && g_aJumpHConst != Address_Null)
        {
            g_fJumpHSteady = CS16_JUMP_HEIGHT_STOCK;
            g_bJumpHPopArmed = false;
            g_iJumpHPopBackTick = -1;
            g_iJumpHPopArmWall = 0;
            CS16_JumpHeightWrite(CS16_JUMP_HEIGHT_STOCK);
            g_bJumpHPatched = false;
            LogMessage("jump_const: restored %.3f (engine jump height)", CS16_JUMP_HEIGHT_STOCK);
        }
        return;
    }

    float h = (v * v) / 1600.0;                 /* g = 800 */
    /* Same NaN-refusing form as the scan: an `or` band lets a NaN through, and here it
     * would go straight into StoreToAddress. */
    /* The address was proved by the [32,64) scan in CS16_JumpHeightResolve; once
     * resolved, the write itself accepts the useful range up to the cvar's 500 u/s
     * ceiling (156.25 u).  Lower bound 16u keeps a malformed tiny value from
     * turning jumps into a stutter. */
    if (!(h >= 16.0 && h <= 160.0))
    {
        LogMessage("jump_const: height %.2f outside the write band [16,160]; nothing written", h);
        return;
    }

    CS16_JumpHeightWrite(h);
    g_fJumpHSteady = h;
    g_bJumpHPatched = true;
    LogMessage("jump_const: height %.2f written for impulse %.3f (listen-host fallback, docs\\72)", h, v);
}


/* ---- docs\73 stage 4: the pop's tier on a host that cannot post-hook ----------
 *
 * The pop's lift is delivered by the jump-function detour writing mv+0x48 (POP-JUMP,
 * docs\66 §5.2).  That detour cannot exist on the client build (docs\72 §六), so on a
 * listen host the pop's injected IN_JUMP runs the engine's OWN jump -- and its height is
 * whatever the constant says.  With the constant at the cs1.6 value every pop is a full
 * 45 u jump: both tiers identical AND taller than the technique asks for.  docs\72 §九
 * recorded the "no POP-JUMP line" half of this; the height half is what this stage fixes.
 *
 * So the constant becomes the delivery channel for exactly ONE tick: arm the tier's
 * height on the command that presses IN_JUMP, put the steady height back on the next
 * command.  The numbers are the detour's own (CS16_PopConstArm mirrors its extraH /
 * velMode solve), the trigger is the detour's own flag (g_bCS16PopJump), and the path
 * only ever runs when the detour is ABSENT and the site is RESOLVED -- a capability
 * probe, never a host check (docs\73 §七).
 *
 * FAIL-CLOSED: no site -> nothing armed (the pop behaves exactly as before this stage);
 * a height outside [0,64) -> nothing armed and the log says so.  [0,32) is allowed HERE
 * and nowhere else: the [32,64) band is the proof that the address holds a jump height,
 * and that proof has already run (CS16_JumpHeightResolve) before a pop can arm.
 *
 * The engine's own formula is sqrt(height * 1600.0) (docs\72 §7.1, static), so the
 * height armed here is the apex the pop gets when sv_gravity is 800 -- the same number
 * the detour solves for. */
bool CS16_JumpHeightSiteReady()
{
    return g_aJumpHConst != Address_Null;
}

bool CS16_JumpHeightArm(float height)
{
    if (!CS16_JumpHeightSiteReady())
        return false;

    if (!(height >= 0.0 && height < 64.0))
    {
        LogMessage("jump_const: pop height %.2f is outside [0,64); nothing armed", height);
        return false;
    }

    CS16_JumpHeightWrite(height);

    g_bJumpHPopArmed    = true;
    /* ONE command (docs\73 stage 4).  A two-command window was tried on 2026-12-12
     * 23:01 and changed nothing: the engine's vz after the pop was 6.12 with a two-command
     * window against 18.62 with one -- exactly one tick of gravity apart (12.5) -- so the
     * window's width is not what limits the tier.  See docs\73 §6.3 for the measurement
     * and the open question (the armed height reaches memory but the pop's takeoff does
     * not come out at sqrt(h*1600)). */
    g_iJumpHPopBackTick = GetGameTickCount() + 1;
    g_iJumpHPopArmWall  = GetTime();
    return true;
}

/* Every command, before anything else: the steady height goes back as soon as the pop's
 * own tick has gone by.  One command late would leave an ordinary jump on the pop's
 * height, which is exactly the bug this path exists to avoid. */
void CS16_JumpHeightRestoreTick()
{
    if (!g_bJumpHPopArmed)
        return;

    /* The tick clock STOPS while the world is paused: the first live run armed 0.79 and
     * sat on it for 40 s because the owner's client was in the menu (measured
     * 2026-12-12 22:44: every FAKEDUCK logged the same tk=29624).  So the window also
     * has a wall-clock deadline -- GetTime() keeps moving while GetGameTickCount() does
     * not -- and a command that ever arrives still reverts on the tick rule first. */
    bool tickDue = (g_iJumpHPopBackTick < 0) || (GetGameTickCount() >= g_iJumpHPopBackTick);
    bool wallDue = (g_iJumpHPopArmWall > 0) && ((GetTime() - g_iJumpHPopArmWall) >= 2);
    if (!tickDue && !wallDue)
        return;

    g_bJumpHPopArmed    = false;
    g_iJumpHPopBackTick = -1;
    g_iJumpHPopArmWall  = 0;

    float back = (g_fJumpHSteady > 0.0) ? g_fJumpHSteady : CS16_JUMP_HEIGHT_STOCK;
    CS16_JumpHeightWrite(back);

}

/* Called from the two places that press IN_JUMP for a duck pop.  Does nothing at all
 * when the detour is present: that one writes mv+0x48 itself and the two channels must
 * never both act on one pop. */
void CS16_PopConstArm(int client = 0)
{
    if (!CS16_JumpHeightSiteReady())
        return;
    if (g_hCS16JumpDetour != null)
        return;

    float hPop = (g_cvCS16DuckPopH != null) ? GetConVarFloat(g_cvCS16DuckPopH) : 18.0;
    if (hPop < 0.0)
        hPop = 0.0;

    /* The height to ARM, and the one place where this channel is not the detour's twin.
     *
     * Measured on the listen host (2026-12-12 23:04, sweep of cs16movement_duck_pop_h):
     *     armed 18 -> apex 17.97 | armed 20 -> 19.99 | armed 37 -> 36.99 (x2) | armed 40 -> 39.99
     * i.e. `apex = max(17.4, armed)`: the armed height IS the arc, and the ~17 u un-crouch
     * only shows through when the armed value is smaller than it (armed 5 -> 17.39).
     *
     * The detour's velocity form instead adds the un-crouch on TOP of the impulse
     * (docs\66 §5.6: 17 + 18 ~= 35).  So to make the SAME knob mean the same thing on
     * both hosts, this channel arms `hPop + CS16_POP_NATIVE` in velocity mode and
     * `hPop - CS16_POP_NATIVE` in displacement mode.  Both then land on the bed's numbers
     * (mode 0 ~17.4 vs 17.83; mode 1 ~35.2 vs ~35.1).
     *
     * The band is [0,64), so hPop > ~46 refuses in velocity mode -- logged, not silent. */
    bool velMode = (g_cvCS16DuckPopMode != null && GetConVarInt(g_cvCS16DuckPopMode) == 1);
    /* Direct landing-tick jump with duck held (modes 0/2 auto-pop): on this channel
     * the armed height IS the apex (sweep 18->17.97), so arm hPop.  A manual
     * release-edge pop (duck already released) still needs the old un-crouch credit. */
    bool directLift = false;
    if (client > 0 && client <= MaxClients)
    {
        directLift = g_bCS16PopDirect[client];
        if (directLift)
            g_bCS16PopDirect[client] = false;
    }
    float extraH;
    if (velMode)
        extraH = hPop + CS16_POP_NATIVE;
    else if (directLift)
        extraH = hPop;
    else
        extraH = hPop - CS16_POP_NATIVE;
    if (extraH < 0.0)
        extraH = 0.0;

    if (!CS16_JumpHeightArm(extraH))
        return;

}

