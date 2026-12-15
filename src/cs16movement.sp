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
/* P2-8: one constant for the trace window. It used to be written three times -- usage
 * said 1..2000, the guard said 2000, and the error message said 1..400, so a rejected
 * request told the operator a range the command would have accepted. */
#define CS16_TRACE_MAX 2000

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
    g_cvCS16Debug = CreateConVar("cs16movement_debug", "0",
        "1 = print a CS16 SPEED line every 16 applies (client, horizontal speed, wish speed, target cap, duck, ground, peak).",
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
    g_cvCS16JumpImpulse = CreateConVar("cs16movement_jump_impulse", "268.328156",
        "Takeoff impulse for a cs1.6 client's jump, u/s. 268.328156 = sqrt(2*800*45), the CS 1.6 value; 0 = keep the engine's 301.98. Applied by a post detour on the engine's jump write, only while the module owns the client, so nothing changes for cs2/baseline clients or for the infected.",
        FCVAR_NOTIFY, true, 0.0, true, 500.0);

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
    g_cvCS16VelServo = CreateConVar("cs16movement_vel_servo", "0",
        "MEASUREMENT KNOB (docs\\31 section 8.7f): 1 = learn the engine's per-tick velocity transform from the realised displacement and pre-scale the CMoveData write by its inverse, so the model's velocity survives the engine's own friction+acceleration. Requires cs16movement_vel_hook 1. 0 = write the model value unmodified. Not a user parameter -- sm_cvar only.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16VtProbe = CreateConVar("cs16movement_vt_probe", "0",
        "MEASUREMENT KNOB (docs\\31 section 8.7f.2): 1 = on the first tick, install read-only POST detours on every vtable slot the movement entry dispatches through and log which slot ran, in order, with the velocity at that point. This is how the function that clamps the delivered speed gets identified instead of guessed. Off by default: it is 12 trampolines and can crash a slot that returns a value.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);
    g_cvCS16VelGain = CreateConVar("cs16movement_vel_gain", "1.0",
        "MEASUREMENT KNOB (docs\\31 section 8.7f): fixed scale applied to the horizontal CMoveData write when cs16movement_vel_servo is 0. 1.0 = write the model value as-is. Only used with cs16movement_vel_hook 1.",
        FCVAR_NOTIFY, true, 0.25, true, 4.0);

    /* P-A (docs\62 §三): the vertical half of the same struct the velocity
     * delivery writes horizontally.  0 = off, which is the shipped behaviour:
     * every other channel that tried to lift a player was overwritten by the
     * engine, so this probe exists to measure whether THIS one is consumed.
     * Not in the managed parameter table (like engine_friction): it is an
     * instrument, armed per client by sm_cs16_mvlift. */
    g_cvCS16MvLift = CreateConVar("cs16movement_mv_lift", "0",
        "MEASUREMENT KNOB (docs\\62 P-A): 0 = off. 1 = write CMoveData+0x48 vz, 2 = write CMoveData+0xA4 (the move's own origin z). Only fires for a client armed by sm_cs16_mvlift, so it cannot change behaviour by itself. This is the test of whether a vertical write on the MOVE (not the entity) is consumed by the engine -- the one channel docs 61 never tried.",
        FCVAR_NOTIFY, true, 0.0, true, 2.0);
    g_cvCS16MvLiftH = CreateConVar("cs16movement_mv_lift_h", "18.0",
        "Height in units the P-A lift probe asks for (CS 1.6 double duck = 18, its second in-air duck = 36). Only read by cs16movement_mv_lift.",
        FCVAR_NOTIFY, true, 0.0, true, 200.0);

    /* B-1 (docs\66 §五): the gate for server-injected jump buttons.  0 = off, so
     * a normal server never ORs a bit into a player's command; the injection is
     * additionally armed per client by sm_cs16_fakejump. */
    g_cvCS16FakeJump = CreateConVar("cs16movement_fakejump", "0",
        "EXPERIMENT (docs\\66 B-1): 1 = honour buttons injected by sm_cs16_fakejump (OR IN_JUMP into the command in OnPlayerRunCmd). 0 = off. This exists to answer one question: does the engine act on a button the server added to the command, or did it read the command before SourceMod saw it?",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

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
        "Which duck pop to deliver: 0 = displacement, acceptance baseline (the engine's un-crouch lifts ~17 u, the impulse pays the difference, total 18 u, airtime ~0.25 s, landing friction untouched). 1 = velocity, long-window variant (the impulse pays the whole height, total ~37 u, airtime ~0.52 s; the landing tick skips friction). 2 = CS 1.6 shape (same 18 u displacement lift as mode 0, but the landing tick of a pop is friction-free like mode 1, so a run of pops keeps its speed the way a CS 1.6 count jump does; docs\77). MANAGED: the cs1.6 menu page switches this.",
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

    /* docs\73 section 8.16: the air probe.  Measured 2026-12-13 11:22: raising
     * cs16movement_aircap lifts the model's own air peak by 56-79 u/s and does NOT
     * move the player's displacement at all.  Before touching any write point the
     * question is WHERE the two numbers diverge, so this logs both on one tick:
     * what this module believes (hspeed, from its own array) and what the engine
     * actually holds (m_vecVelocity). */
    g_cvCS16AirProbe = CreateConVar("cs16movement_air_probe", "0",
        "TEST INSTRUMENT (docs 73 section 8.16): 1 = while a cs1.6 client is airborne, write AIRP lines every 4 ticks into cs16_trace.log with the model's horizontal speed, the engine's m_vecVelocity horizontal speed and the takeoff speed. Diagnostic only; 0 = off.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* docs\73 section 8.20: the ground/air SPEED probe.  friction 4 takes a 250 u/s
     * run to zero in ~0.25 s, i.e. ~16 ticks, so the 1 Hz stats dump cannot sample
     * the decay at all -- every friction reading before this was guesswork. */
    g_cvCS16SpeedProbe = CreateConVar("cs16movement_speed_probe", "0",
        "TEST INSTRUMENT (docs 73 section 8.20): 1 = log SPDP lines EVERY tick (ground and air) with the model's horizontal speed, the wish target, ground and move flags. Diagnostic only; 0 = off.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* The CJ/DCJ/MCJ vocabulary is a COUNT, so the window that decides whether a
     * pop still belongs to this takeoff is a first-class number, not a constant
     * buried in the code.  2 s covers a CJ's ground pops plus the airstrafe that
     * follows a single pop; anything longer is a different approach. */
    g_cvCS16DuckCountWindow = CreateConVar("cs16movement_duck_count_window", "2.0",
        "Seconds within which a ground duck pop still counts toward the next takeoff's ducks (CJ / DCJ / MCJ). 0 = never expire the run (bench only: a long walk would then carry pops into an unrelated jump).",
        FCVAR_NOTIFY, true, 0.0, true, 60.0);

    /* P-B test surface: the pop is defined by a RELEASE edge, so a keyboard-free
     * crouch tap (press N commands, then let go) is required to exercise it. */
    g_cvCS16FakeMove = CreateConVar("cs16movement_fakemove", "0",
        "TEST KNOB (docs\\66 P-E follow-up): 1 = honour sm_cs16_fakemove, which presses IN_FORWARD for N commands. 0 = off. This is the horizontal counterpart of the IN_JUMP injection: it drives the engine's OWN wish (from the player's view angles) instead of the model's, which is the only way to get real displacement on a bed with no keyboard.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* docs\72: the listen-server escape hatch.  Off by default so a client-hosted game
     * cannot be killed by a detour whose return address does not resolve on that build;
     * 1 = run the same install ladder the dedicated server runs. */
    g_cvCS16ListenDetours = CreateConVar("cs16movement_listen_detours", "0",
        "docs\\72: 1 = try the cs16 jump-impulse POST detour on a non-dedicated (listen / local) server as well. Default 0 because that hook cannot exist there: DHooks accepts both return shapes and still dies at the first call ('Failed to find return address of original function'), i.e. the client build's jump function is not post-hookable. Every PRE hook (SetupMove / FullWalkMove / Friction / CheckParameters) is installed on all hosts regardless -- this cvar only governs the one post hook. Dedicated servers ignore it.",
        FCVAR_NOTIFY, true, 0.0, true, 1.0);

    /* docs\73 §8.7: 0 = off; N = write the whole stats dump into cs16_trace.log every
     * N seconds.  For human-movement tests, where the console must stay closed. */
    g_cvCS16StatsEvery = CreateConVar("cs16movement_stats_every", "0",
        "0 = off. N = write the stats dump (same lines as sm_cs16_stats log) into cs16_trace.log every N seconds. Diagnostic; used by the local-host suites so a burst of human movement can be read back without touching the console.",
        FCVAR_NOTIFY, true, 0.0, true, 60.0);

    g_cvCS16FakeDuck = CreateConVar("cs16movement_fakeduck", "0",
        "TEST KNOB (docs\\66 P-B): 1 = honour sm_cs16_fakeduck, which presses IN_DUCK for N commands and then releases it. 0 = off. Exists because a duck pop is defined by the release edge and the bed has no keyboard.",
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
    RegAdminCmd("sm_cs16_stats", CS16_Cmd_Stats, ADMFLAG_ROOT,
                "Print per-client cs1.6 movement readings (model, state, last speed, target cap, peak). 'sm_cs16_stats reset' zeroes the peaks so the next run measures on its own.");
    RegAdminCmd("sm_cs16_anchor", CS16_Cmd_Anchor, ADMFLAG_ROOT,
                "Record the caller's (or #userid's) position and view angles as the measurement anchor.");
    RegAdminCmd("sm_cs16_reset", CS16_Cmd_ResetPos, ADMFLAG_ROOT,
                "Teleport back to the saved anchor and clear the peak, so every run starts from the same spot.");
    RegAdminCmd("sm_cs16_setpos", CS16_Cmd_SetPos, ADMFLAG_ROOT,
                "Place a player at an absolute position: sm_cs16_setpos <x> <y> <z> <pitch> <yaw> [#userid].");
    RegAdminCmd("sm_cs16_probe", CS16_Cmd_Probe, ADMFLAG_ROOT,
                "Run the P6 edge ray once from the target's feet with an explicit yaw: sm_cs16_probe <yaw> [#userid]. Read-only; for K8 without keyboard input.");
    RegAdminCmd("sm_cs16_forcewish", CS16_Cmd_ForceWish, ADMFLAG_ROOT,
                "Test-only: inject a wish direction for N ticks so the tick path can be exercised without keyboard input: sm_cs16_forcewish <x> <y> <ticks> [#userid].");
    RegAdminCmd("sm_cs16_trace", CS16_Cmd_Trace, ADMFLAG_ROOT,
                "Test-only: record the next N ticks of the REAL input into cs16_trace.log as K1T lines (view yaw, buttons, state, velocity, wish), so an offline recompute can be fed the sequence that actually happened instead of assuming a uniform turn: sm_cs16_trace <ticks> [#userid] (max 2000).");
    RegAdminCmd("sm_cs16_callrate", CS16_Cmd_CallRate, ADMFLAG_ROOT,
                "Q1 of docs\\39: call it twice to bracket a window and it prints how often PostThink and the FullWalkMove pre-hook ran per game tick, per client. This is what decides whether the velocity write-back can move into the pre-hook; call it once first to arm.");
    RegAdminCmd("sm_cs16_mvlift", CS16_Cmd_MvLift, ADMFLAG_ROOT,
                "P-A of docs\\62: arm N vertical writes on the MOVE (not the entity) and log what the engine did with them on the next entry. sm_cs16_mvlift <mode 0|1|2> [n] [#userid] -- 0 prints the counters, 1 writes CMoveData+0x48 vz, 2 writes CMoveData+0xA4 origin z. Requires cs16movement_mv_lift != 0.");
    RegAdminCmd("sm_cs16_fakejump", CS16_Cmd_FakeJump, ADMFLAG_ROOT,
                "B-1 of docs\\66: inject IN_JUMP into the next N commands of a client and log whether the engine acts on it. sm_cs16_fakejump <n> [#userid]; requires cs16movement_fakejump 1. This is the test that decides whether a server can make a player jump at all.");
    RegAdminCmd("sm_cs16_fakemove", CS16_Cmd_FakeMove, ADMFLAG_ROOT,
                "P-E of docs\\66: press IN_FORWARD for N commands so the ENGINE builds the wish (the horizontal counterpart of sm_cs16_fakejump). sm_cs16_fakemove <ticks 1..2000> [#userid]; requires cs16movement_fakemove 1. Direction is the player's own view angles.");
    RegAdminCmd("sm_cs16_fakeduck", CS16_Cmd_FakeDuck, ADMFLAG_ROOT,
                "P-B of docs\\66: press IN_DUCK for N commands and then release it, so a duck pop can be exercised without a keyboard. sm_cs16_fakeduck <ticks 1..512> [#userid]; requires cs16movement_fakeduck 1 and cs16movement_duck_pop 1 to produce a lift.");
    RegAdminCmd("sm_cs16_addr", CS16_Cmd_Addr, ADMFLAG_ROOT,
                "docs\\73 stage 1: resolve a gamedata Addresses entry and print the address plus its first eight bytes, then look for the jump-height constant inside it. sm_cs16_addr [<gamedata file>] [<Addresses entry>]; no arguments = cs16movement / CS16_JumpImpulse_Addr, i.e. exactly what the listen-host impulse fallback resolves. Read-only.");

    RegAdminCmd("sm_cs2m_log", CS2M_Cmd_Log, ADMFLAG_ROOT,
                "docs\\73 §8.13: write one greppable line per client for the MOVEMENT layer (engine-speed target, the real m_flMaxspeed prop, the client's horizontal velocity) into cs16_trace.log as 'MSTAT ...'. Exists because the cs16 stats dump's speed= is a cs16-model internal and goes stale whenever the cs2 source is active, which is exactly when the engine speed path has to be measured.");
    CreateTimer(1.0, CS16_StatsTimer, _, TIMER_REPEAT);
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
}

/* Q1 (docs\39): did the engine step once per client command, or fewer?
 *
 * The whole next round -- moving the velocity write-back out of PostThink and into
 * the FullWalkMove pre-hook so the physics can be applied once per game tick --
 * only makes sense if that pre-hook runs once per command.  Nobody had counted it
 * against the tick: the 44-call/39-tick figure is PostThink's, and the pre-hook
 * counter (fseen) mixes in every bot on the bed.
 *
 * Two calls bracket a window: the first arms, the second prints per-client deltas
 * over the ticks between them and re-arms.  Read-only, no writes, no state that
 * outlives the command.
 */
public Action CS16_Cmd_CallRate(int client, int args)
{
    static int s_iTick = -1;
    static int s_iPre[MAXPLAYERS + 1];
    static int s_iPost[MAXPLAYERS + 1];
    /* docs\39 §4.4/§4.5: the split this round introduced -- integration steps,
     * repeat calls in one tick, steps paid for with a dt multiplier, and
     * pre-hook writes that used the current tick's model value.  Read together
     * they say whether "once per tick" is actually what the engine does. */
    static int s_iPhys[MAXPLAYERS + 1];
    static int s_iRep[MAXPLAYERS + 1];
    static int s_iGap[MAXPLAYERS + 1];
    static int s_iFresh = 0;

    int now = GetGameTickCount();
    if (s_iTick < 0)
    {
        s_iTick = now;
        s_iFresh = g_iCS16PreFreshWrites;
        for (int i = 1; i <= MaxClients; i++)
        {
            s_iPre[i] = g_iCS16PreCalls[i];
            s_iPost[i] = g_iCS16PostCalls[i];
            s_iPhys[i] = g_iCS16PhysTicks[i];
            s_iRep[i] = g_iCS16RepeatTicks[i];
            s_iGap[i] = g_iCS16GapTicks[i];
        }
        ReplyToCommand(client, "[CS16] callrate armed tick=%d; call again after the window", now);
        return Plugin_Handled;
    }

    int ticks = now - s_iTick;
    float tf = (ticks > 0) ? float(ticks) : 1.0;
    int printed = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        int dPre = g_iCS16PreCalls[i] - s_iPre[i];
        int dPost = g_iCS16PostCalls[i] - s_iPost[i];
        int dPhys = g_iCS16PhysTicks[i] - s_iPhys[i];
        int dRep = g_iCS16RepeatTicks[i] - s_iRep[i];
        int dGap = g_iCS16GapTicks[i] - s_iGap[i];
        int dFresh = g_iCS16PreFreshWrites - s_iFresh;
        /* Always move the baseline, even when nothing happened: leaving it behind
         * would print a delta that spans two windows the next time round. */
        s_iPre[i] = g_iCS16PreCalls[i];
        s_iPost[i] = g_iCS16PostCalls[i];
        s_iPhys[i] = g_iCS16PhysTicks[i];
        s_iRep[i] = g_iCS16RepeatTicks[i];
        s_iGap[i] = g_iCS16GapTicks[i];
        if (dPre == 0 && dPost == 0)
            continue;
        ReplyToCommand(client,
                       "[CS16] callrate client=%d ticks=%d pre=%d post=%d pre_per_tick=%.3f post_per_tick=%.3f phys=%d rep=%d gap=%d fresh=%d",
                       i, ticks, dPre, dPost, float(dPre) / tf, float(dPost) / tf,
                       dPhys, dRep, dGap, dFresh);
        printed++;
    }
    s_iFresh = g_iCS16PreFreshWrites;
    if (printed == 0)
        ReplyToCommand(client, "[CS16] callrate ticks=%d no calls in the window (client idle or gone)", ticks);

    s_iTick = now;
    return Plugin_Handled;
}

/* Measurement read-out: the server is the only place a speed can be read
 * without trusting the client's HUD, and it is what K1/K9 are judged on. */
/* One line of the stats dump, to the console or into cs16_trace.log.  VFormat is what
 * makes this a two-line change instead of five rewritten format strings. */
void CS16_StatsEmit(int client, bool toLog, const char[] fmt, any ...)
{
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 4);
    if (toLog) LogToFile("cs16_trace.log", "STATS %s", buf);
    else       ReplyToCommand(client, "%s", buf);
}

void CS16_StatsDump(int client, bool toLog, bool reset)
{

    int shown = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;

        if (reset)
        {
            g_fCS16Peak[i] = 0.0;
            g_fCS16LastSpeed[i] = 0.0;
            g_iCS16Tick[i] = 0;
            /* The position channel restarts too, or the first sample of the new
             * run would be a delta against the end of the old one. */
            g_fCS16PosPeak[i] = 0.0;
            g_bCS16OriginValid[i] = false;
        }

        /* docs\73 §8.7: `wpn=` and `derived=` say WHERE the target came from.  Without them
         * a machine cannot tell "the knob moved the target" from "the weapon table
         * overruled the knob" -- which is exactly what happened on the first run of
         * local_host_speed.ps1 (maxvelocity 300 -> target still 250, because
         * CS16_BaseSpeedRaw prefers the cs1.6 weapon table). */
        bool derivedBase = false;
        float rawBase = CS16_BaseSpeedRaw(i, derivedBase);
        char wpn[64];
        GetClientWeapon(i, wpn, sizeof(wpn));
        CS16_StatsEmit(client, toLog, "[CS16] client=%d %N model=%d state=%d speed=%.2f target=%.1f peak=%.2f ppeak=%.2f land=%.2f landN=%d edge=%d eprobe=%d ehit=%d esolid=%d enowish=%d fric=%d fseen=%d fthis=%d fcli=%d wish=%.2f,%.2f base=%.1f derived=%d capref=%d sust=%d,%d wpn=%s",
                       i, i, g_eCS16Model[i], g_iCS16State[i],
                       g_fCS16LastSpeed[i], g_fCS16LastTarget[i], g_fCS16Peak[i],
                       g_fCS16PosPeak[i],
                       g_fCS16LandDrop[i], g_iCS16LandCount[i], g_iCS16EdgeTicks[i],
                       g_iCS16EdgeProbes[i], g_iCS16EdgeHits[i], g_iCS16EdgeSolid[i],
                       g_iCS16EdgeNoWish[i], g_iCS16FricWrites, g_iCS16FricSeen, g_iCS16FricThis, g_iCS16FricCli, g_fCS16Wish[i][0], g_fCS16Wish[i][1],
                       rawBase, derivedBase ? 1 : 0, g_iCS16BaseCapRefused, g_iSustainWrites, g_iSustainReject[8], wpn);

        /* Delivery channel (docs\31 §8.7f): what the pre-hook wrote, what the
         * engine realised for it, and the gain the servo is using now.  A gain
         * of 1.000 with q of 1.000 means nothing was learned yet (no tick moved
         * fast enough to be sampled). */
        CS16_StatsEmit(client, toLog, "[CS16] servo client=%d hook=%d gain=%.3f q=%.3f dsp=%.1f wrote=%.1f n=%d sat=%d writes=%d",
                       i,
                       (g_cvCS16VelHook != null && GetConVarBool(g_cvCS16VelHook)) ? 1 : 0,
                       g_fCS16VelGainCur[i], g_fCS16VelQ[i], g_fCS16VelDsp[i],
                       g_fCS16VelWrote[i], g_iCS16VelServoTicks, g_iCS16VelSat, g_iCS16FricWrites);

        /* Identity + gate: a reading is only meaningful when this client is
         * actually being driven by the module.  Without it a failed switch
         * reads as "the physics produces nothing" (HANDOVER §37.11). */
        char reason[24];
        CS16_TakeoverReason(i, reason, sizeof(reason));
        CS16_StatsEmit(client, toLog, "[CS16] who client=%d userid=%d team=%d alive=%d active=%d reason=%s name=%N",
                       i, GetClientUserId(i), GetClientTeam(i),
                       IsPlayerAlive(i) ? 1 : 0, StrEqual(reason, "ok") ? 1 : 0, reason, i);

        /* Test-bed anchor: where the player stands and where they look, so a
         * movement run can be repeated from the same spot. */
        float origin[3];
        float angles[3];
        GetClientAbsOrigin(i, origin);
        GetClientEyeAngles(i, angles);
        /* %.2f, not %.0f (2026-12-09): the position line is the only engine-side
         * sample available when the cs1.6 model is NOT driving (a `cs2` baseline
         * run), and an integer reading is +-0.5 u -- 10 % of one 50 ms step at
         * 190 u/s, which is exactly the signal an A/B run has to resolve. */
        CS16_StatsEmit(client, toLog, "[CS16] anchor client=%d pos=%.2f,%.2f,%.2f ang=%.1f,%.1f",
                       i, origin[0], origin[1], origin[2], angles[0], angles[1]);

        /* docs\61 P2: the duck half of the KZ work.  `held` is the PLAYER's button
         * (what the physics now follows), `partial/full` splits the releases, and
         * `lift` is what the last half-duck release actually moved -- the number a
         * tuning session needs, because the bound is a hull trace and a blocked
         * release is not a bug. */
        CS16_StatsEmit(client, toLog, "[CS16] duck client=%d held=%d partial=%d full=%d slides=%d boosts=%d air_bank=%d air_spent=%d lift=%.1f air_duck=%d slide_on=%d limit=%.1f",
                       i, g_bCS16DuckHeld[i] ? 1 : 0,
                       g_iCS16DuckPartialReleases[i], g_iCS16DuckFullReleases[i],
                       g_iCS16DuckSlides[i], g_iCS16DuckBoosts[i],
                       g_iCS16DuckAirCounts[i], g_iCS16DuckAirSpent[i], g_fCS16DuckLiftLast[i],
                       (g_cvCS16AirDuck != null && GetConVarBool(g_cvCS16AirDuck)) ? 1 : 0,
                       (g_cvCS16DuckSlide != null && GetConVarBool(g_cvCS16DuckSlide)) ? 1 : 0,
                       (g_cvCS16DuckLift != null) ? GetConVarFloat(g_cvCS16DuckLift) : 0.0);

        /* P-B (docs\66): the pop channel gets its own line, because "the duck was
         * released" and "the release became a lift" are different facts and the
         * earlier round lost time reading one as the other.  fires = presses we
         * injected, jumps = detours that answered with sqrt(2gh), lands = air
         * phases closed without opening a jump record. */
        CS16_StatsEmit(client, toLog, "[CS16] buffer=%d fires=%d", GetConVarInt(g_cvCS16JumpBuffer), g_iCS16BufferFires);

        /* docs\71: the auto-bhop pair, with this client's fire count -- the pair that
         * answers "is it on" and "did it ever happen for this player".
         *
         * `self=` is spelled like the engine-cap line's `self=` (docs\31) and it counts
         * BOTH scopes for this client.  It was printed as `own=` for one round, which
         * read as "the 个人 scope" and was wrong on 2026-12-12 19:42 (全服 run showed
         * own=46 with hold=0).  A label that names the wrong thing is the kind of
         * defect this repo keeps paying for; keep it `self`. */
        CS16_StatsEmit(client, toLog, "[CS16] bhop client=%d hold=%d auto=%d fires=%d self=%d",
                       i,
                       (g_cvCS16BhopHold != null && GetConVarBool(g_cvCS16BhopHold)) ? 1 : 0,
                       (g_cvCS16BhopAuto != null && GetConVarBool(g_cvCS16BhopAuto)) ? 1 : 0,
                       g_iCS16BhopFires, g_iCS16BhopHoldFires[i]);

        CS16_StatsEmit(client, toLog, "[CS16] pop client=%d fires=%d jumps=%d lands=%d on=%d h=%.1f mode=%d nofric=%d pending=%d air=%d air2=%d/%d autopop=%d hold=%d self=%d",
                       i, g_iCS16PopFires, g_iCS16PopJumps, g_iCS16PopLands,
                       (g_cvCS16DuckPop != null && GetConVarBool(g_cvCS16DuckPop)) ? 1 : 0,
                       (g_cvCS16DuckPopH != null) ? GetConVarFloat(g_cvCS16DuckPopH) : 0.0,
                       (g_cvCS16DuckPopMode != null) ? GetConVarInt(g_cvCS16DuckPopMode) : -1,
                       g_iCS16PopNoFricTicks[i],
                       g_bCS16PopJump[i] ? 1 : 0, g_bCS16PopAir[i] ? 1 : 0,
                       g_iCS16PopAirFires, g_iCS16PopAirRels,
                       (g_cvCS16DuckPopAuto != null && GetConVarBool(g_cvCS16DuckPopAuto)) ? 1 : 0,
                       /* docs\71: `hold` is the switch, `holdfires` is that
                        * CLIENT's count -- the pair that answers "is it on" and
                        * "did it ever happen for this player". */
                       (g_cvCS16DuckPopHold != null && GetConVarBool(g_cvCS16DuckPopHold)) ? 1 : 0,
                       g_iCS16AutoPopFires[i]);

        /* KZ telemetry (T3.0): the last jump's distance / air time / speeds and
         * the landing-speed series, so K4 and K3 have numbers instead of feel. */
        if (g_iCS16JumpCount[i] > 0)
        {
            char series[160];
            series[0] = '\0';
            int n = (g_iCS16BhopCount[i] < CS16_BHOP_SERIES) ? g_iCS16BhopCount[i] : CS16_BHOP_SERIES;
            for (int k = 0; k < n; k++)
            {
                char one[16];
                Format(one, sizeof(one), "%s%.1f", (k == 0) ? "" : ",", g_fCS16BhopSeries[i][k]);
                StrCat(series, sizeof(series), one);
            }
            char kindBuf[8];
        CS16_DuckCountName(g_iCS16JumpKind[i], kindBuf, sizeof(kindBuf));
        CS16_StatsEmit(client, toLog, "[CS16] kz client=%d len=%.0f path=%.0f air=%d take=%.1f land=%.1f vz=%.1f apex=%.1f dz=%.1f airpk=%.2f airx=%.2f tk0=%d tk1=%d tdt=%.4f jumps=%d ducks=%d kind=%s bhop=%s",
                           i, g_fCS16LastJumpLen[i], g_fCS16LastJumpAirPath[i], g_iCS16LastJumpAir[i],
                           g_fCS16LastJumpTake[i], g_fCS16LastJumpLand[i],
                           g_fCS16JumpVz[i], g_fCS16JumpApex[i], g_fCS16JumpDz[i],
                           g_fCS16LastJumpAirPeak[i],
                           g_fCS16LastJumpAirPeak[i] - g_fCS16LastJumpTake[i],
                           g_iCS16JumpTakeTick[i], g_iCS16JumpLandTick[i],
                           (float(g_iCS16JumpLandTick[i] - g_iCS16JumpTakeTick[i]) * GetTickInterval()),
                           g_iCS16JumpCount[i], g_iCS16JumpDucks[i], kindBuf, series);
        }
        shown++;
    }

    if (shown == 0)
        CS16_StatsEmit(client, toLog, "[CS16] no clients connected");
}

/* docs\73 §8.7: the command and the timer share one dump.  The timer exists because a
 * human-movement burst cannot be followed by a console read: the console has to be CLOSED
 * for the keyboard to reach the game, and toggling it back with a synthetic key press is
 * unreliable (measured 2026-12-12 23:52: two bursts, two dumps landed, two came back
 * empty).  With `cs16movement_stats_every 2` the plugin writes the dump itself and a
 * suite only has to read the file afterwards. */
public Action CS16_Cmd_Stats(int client, int args)
{
    bool reset = false;
    bool toLog = false;
    if (args >= 1)
    {
        char arg[16];
        GetCmdArg(1, arg, sizeof(arg));
        reset = StrEqual(arg, "reset", false);
        toLog = StrEqual(arg, "log", false);
    }
    CS16_StatsDump(client, toLog, reset);
    return Plugin_Handled;
}

/* docs\73 §8.13: the movement layer's own file sink.  The cs16 dump's speed= is
 * g_fCS16LastSpeed, which only the cs16 model updates, so it is stale exactly
 * when the cs2 source is active -- and that is when the engine speed path
 * (cs2movement_engine_speed -> m_flMaxspeed) has to be measured.  This writes the
 * three numbers that settle it: the target the layer wants, the value the
 * m_flMaxspeed property actually holds right now (a per-player write that
 * survived), and the client's horizontal velocity (what the engine did with it). */
public Action CS2M_Cmd_Log(int client, int args)
{
    int written = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;
        float v[3];
        GetEntPropVector(i, Prop_Data, "m_vecVelocity", v);
        float hspeed = SquareRoot(v[0] * v[0] + v[1] * v[1]);
        float engTarget = CS2M_MoveEngineTarget(i);
        float maxfs = GetEntPropFloat(i, Prop_Data, "m_flMaxspeed");
        LogToFile("cs16_trace.log", "MSTAT client=%d model=%d enginespeed=%d write_props=%d speed_enforce=%d engine_target=%.2f m_flMaxspeed=%.2f vel=%.2f",
                  i, g_eCS16Model[i],
                  CS2_CvInt("cs2movement_engine_speed"),
                  CS2_CvInt("cs2movement_write_props"),
                  CS2_CvInt("cs2movement_speed_enforce"),
                  engTarget, maxfs, hspeed);
        written++;
    }
    LogToFile("cs16_trace.log", "MSTAT done clients=%d", written);
    if (client > 0 && IsClientInGame(client))
        ReplyToCommand(client, "[CS2Movement] cs2m log: %d client line(s) into cs16_trace.log", written);
    else
        PrintToServer("[CS2Movement] cs2m log: %d client line(s) into cs16_trace.log", written);
    return Plugin_Handled;
}

float g_fCS16StatsEveryAcc = 0.0;

public Action CS16_StatsTimer(Handle timer)
{
    if (g_cvCS16StatsEvery == null || GetConVarFloat(g_cvCS16StatsEvery) <= 0.0)
    {
        g_fCS16StatsEveryAcc = 0.0;
        return Plugin_Continue;
    }

    g_fCS16StatsEveryAcc += 1.0;
    if (g_fCS16StatsEveryAcc < GetConVarFloat(g_cvCS16StatsEvery))
        return Plugin_Continue;

    g_fCS16StatsEveryAcc = 0.0;
    CS16_StatsDump(0, true, false);
    return Plugin_Continue;
}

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

int CS16_ResolveTarget(int client, int args, int argIndex)
{
    if (args >= argIndex)
    {
        char who[64];
        GetCmdArg(argIndex, who, sizeof(who));
        int target = CS16_ResolvePlayer(client, who);
        if (target <= 0)
            ReplyToCommand(client, "%s no client matches '%s' (use #userid, the client index, or a name)",
                           CS2U_PREFIX, who);
        return target;
    }
    if (client > 0 && client <= MaxClients && IsClientInGame(client))
        return client;

    ReplyToCommand(client, "%s from the console, name a target: #userid", CS2U_PREFIX);
    return -1;
}

/* Remember where the player stands and looks, so a run can be repeated from
 * the same spot instead of drifting to the end of the road. */
public Action CS16_Cmd_Anchor(int client, int args)
{
    int target = CS16_ResolveTarget(client, args, 1);
    if (target <= 0)
        return Plugin_Handled;

    GetClientAbsOrigin(target, g_fCS16AnchorPos[target]);
    GetClientEyeAngles(target, g_fCS16AnchorAng[target]);
    g_bCS16Anchor[target] = true;

    ReplyToCommand(client, "%s anchor client=%d pos=%.0f,%.0f,%.0f ang=%.1f,%.1f",
                   CS2U_PREFIX, target,
                   g_fCS16AnchorPos[target][0], g_fCS16AnchorPos[target][1], g_fCS16AnchorPos[target][2],
                   g_fCS16AnchorAng[target][0], g_fCS16AnchorAng[target][1]);
    return Plugin_Handled;
}

public Action CS16_Cmd_ResetPos(int client, int args)
{
    int target = CS16_ResolveTarget(client, args, 1);
    if (target <= 0)
        return Plugin_Handled;

    if (!g_bCS16Anchor[target])
    {
        ReplyToCommand(client, "%s no anchor for client=%d (sm_cs16_anchor first)", CS2U_PREFIX, target);
        return Plugin_Handled;
    }

    float zero[3] = {0.0, 0.0, 0.0};
    TeleportEntity(target, g_fCS16AnchorPos[target], g_fCS16AnchorAng[target], zero);
    CS16_PhysicsReset(target);

    ReplyToCommand(client, "%s reset client=%d to anchor (peak cleared)", CS2U_PREFIX, target);
    return Plugin_Handled;
}

/* Absolute placement, so the anchor can be established without walking there. */
public Action CS16_Cmd_SetPos(int client, int args)
{
    if (args < 5)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_setpos <x> <y> <z> <pitch> <yaw> [#userid]", CS2U_PREFIX);
        return Plugin_Handled;
    }

    float pos[3];
    float ang[3];
    char arg[32];

    for (int i = 0; i < 3; i++)
    {
        GetCmdArg(i + 1, arg, sizeof(arg));
        pos[i] = StringToFloat(arg);
    }
    for (int i = 0; i < 2; i++)
    {
        GetCmdArg(i + 4, arg, sizeof(arg));
        ang[i] = StringToFloat(arg);
    }
    ang[2] = 0.0;

    int target = CS16_ResolveTarget(client, args, 6);
    if (target <= 0)
        return Plugin_Handled;

    float zero[3] = {0.0, 0.0, 0.0};
    TeleportEntity(target, pos, ang, zero);
    CS16_PhysicsReset(target);

    ReplyToCommand(client, "%s setpos client=%d pos=%.0f,%.0f,%.0f ang=%.1f,%.1f",
                   CS2U_PREFIX, target, pos[0], pos[1], pos[2], ang[0], ang[1]);
    return Plugin_Handled;
}

/* P6 diagnostics without input: run the edge ray once and print what it found.
 * The tick path needs a live wish vector, and that needs a keyboard; this does
 * not, so the geometry can be judged on a dedicated server. */
public Action CS16_Cmd_Probe(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_probe <yaw> [#userid]", CS2U_PREFIX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 2);
    if (target <= 0)
        return Plugin_Handled;

    char arg[16];
    GetCmdArg(1, arg, sizeof(arg));
    float yaw = StringToFloat(arg);

    float wish[3];
    wish[0] = Cosine(DegToRad(yaw));
    wish[1] = Sine(DegToRad(yaw));
    wish[2] = 0.0;

    float hitPos[3];
    float dist = CS16_DebugEdgeRay(target, wish, hitPos);

    float origin[3];
    GetClientAbsOrigin(target, origin);
    ReplyToCommand(client, "[CS16] probe client=%d pos=%.1f,%.1f,%.1f yaw=%.1f dist=%.2f hitpos=%.1f,%.1f,%.1f",
                   target, origin[0], origin[1], origin[2], yaw, dist,
                   hitPos[0], hitPos[1], hitPos[2]);
    return Plugin_Handled;
}

/* Test-only wish injection (see g_iCS16ForceTicks).  Exists because this host
 * cannot deliver letter keys to the game (IME), so the tick path would
 * otherwise be untestable; it is ROOT-only, tick-bounded and inert by default. */
public Action CS16_Cmd_ForceWish(int client, int args)
{
    if (args < 3)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_forcewish <x> <y> <ticks> [#userid]", CS2U_PREFIX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 4);
    if (target <= 0)
        return Plugin_Handled;

    char a1[16];
    char a2[16];
    char a3[16];
    GetCmdArg(1, a1, sizeof(a1));
    GetCmdArg(2, a2, sizeof(a2));
    GetCmdArg(3, a3, sizeof(a3));

    float dx = StringToFloat(a1);
    float dy = StringToFloat(a2);
    int ticks = StringToInt(a3);
    float len = SquareRoot(dx * dx + dy * dy);
    if (len < 0.001 || ticks <= 0)
    {
        ReplyToCommand(client, "%s forcewish needs a non-zero direction and ticks > 0", CS2U_PREFIX);
        return Plugin_Handled;
    }
    /* Hard bound (1.0.23): the injection has no other expiry, so a typo such as
     * "999999" would drive the player in one direction until it dies.  600 ticks
     * is ~9.4 s at 64 tick -- longer than any K-run segment, short enough to be
     * harmless if the operator forgets about it. */
    if (ticks > CS16_FORCEWISH_MAX_TICKS)
    {
        ReplyToCommand(client, "%s forcewish ticks capped at %d (got %d); split the run instead",
                       CS2U_PREFIX, CS16_FORCEWISH_MAX_TICKS, ticks);
        ticks = CS16_FORCEWISH_MAX_TICKS;
    }

    g_fCS16ForceWish[target][0] = dx / len;
    g_fCS16ForceWish[target][1] = dy / len;
    g_fCS16ForceWish[target][2] = 0.0;
    g_iCS16ForceTicks[target] = ticks;
    g_iCS16ForceTickNum[target] = 0;

    ReplyToCommand(client, "[CS16] forcewish client=%d dir=%.2f,%.2f ticks=%d",
                   target, g_fCS16ForceWish[target][0], g_fCS16ForceWish[target][1], ticks);
    return Plugin_Handled;
}

/* B-1 (docs\66 §五): arm N injected IN_JUMP presses on one client.  The answer
 * this produces is binary -- either the engine jumps or it does not -- so the
 * reply carries the state a reader needs to judge it without opening the log:
 * the fire counter, whether the client is on the ground, and the land counter
 * (which the physics tick increments on every real takeoff). */
public Action CS16_Cmd_FakeJump(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_fakejump <n> [#userid]  (n 0..600; requires cs16movement_fakejump 1)", CS2U_PREFIX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 2);
    if (target <= 0)
        return Plugin_Handled;

    char a[16];
    GetCmdArg(1, a, sizeof(a));
    int n = StringToInt(a);
    if (n < 0)
        n = 0;
    if (n > 600)
        n = 600;

    g_iCS16FakeJump[target] = n;
    ReplyToCommand(client, "[CS16] fakejump client=%d n=%d fires=%d ground=%d landN=%d vz_ok=%d",
                   target, n, g_iCS16FakeJumpFires,
                   ((GetEntityFlags(target) & FL_ONGROUND) != 0) ? 1 : 0,
                   g_iCS16LandCount[target],
                   (g_bCS16JumpArmed[target]) ? 1 : 0);
    if (g_cvCS16FakeJump == null || !GetConVarBool(g_cvCS16FakeJump))
        ReplyToCommand(client, "%s note: cs16movement_fakejump is 0, so the injection is ignored -- sm_cvar cs16movement_fakejump 1", CS2U_PREFIX);
    return Plugin_Handled;
}

/* P-E follow-up (docs\66 §5.4.3): press IN_FORWARD for N commands.  Bounded so a
 * typo cannot drive a player across the map; 2000 ticks is ~31 s at 64 Hz. */
public Action CS16_Cmd_FakeMove(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_fakemove <ticks 1..2000> [#userid]  (requires cs16movement_fakemove 1)", CS2U_PREFIX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 2);
    if (target <= 0)
        return Plugin_Handled;

    char a[32];
    GetCmdArg(1, a, sizeof(a));
    int n = StringToInt(a);
    if (n < 1)
        n = 1;
    if (n > 2000)
        n = 2000;

    g_iCS16FakeMove[target] = n;
    ReplyToCommand(client, "[CS16] fakemove client=%d ticks=%d (%d ms) fires=%d ground=%d",
                   target, n, RoundToNearest(float(n) * GetTickInterval() * 1000.0),
                   g_iCS16FakeMoveFires,
                   ((GetEntityFlags(target) & FL_ONGROUND) != 0) ? 1 : 0);
    if (g_cvCS16FakeMove == null || !GetConVarBool(g_cvCS16FakeMove))
        ReplyToCommand(client, "%s note: cs16movement_fakemove is 0, so the injection is ignored -- sm_cvar cs16movement_fakemove 1", CS2U_PREFIX);
    return Plugin_Handled;
}

/* P-B (docs\66): press-and-release a crouch tap.  N is bounded by the full-duck
 * threshold on purpose: the pop is the PARTIAL release, so a tap longer than
 * cs16movement_duck_full_ms (400 ms = ~25 ticks at 64 Hz) would be a full duck
 * and must not be mistaken for the technique. */
public Action CS16_Cmd_FakeDuck(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_fakeduck <ticks 1..512> [#userid]  (requires cs16movement_fakeduck 1)", CS2U_PREFIX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 2);
    if (target <= 0)
        return Plugin_Handled;

    char a[16];
    GetCmdArg(1, a, sizeof(a));
    int n = StringToInt(a);
    if (n < 1)
        n = 1;
    /* 512, not 64 (docs\73 §8.7): a duck TAP is <16 commands, but a bench that has to
     * read a value WHILE crouched needs the crouch to outlive its own typing -- 64
     * commands is 0.5 s and the read landed after the release every time (measured
     * 2026-12-12 23:39: held=0 with 400 requested, clamped to 64). */
    if (n > 512)
        n = 512;

    g_iCS16FakeDuck[target] = n;
    ReplyToCommand(client, "[CS16] fakeduck client=%d ticks=%d (%d ms) fires=%d pop_on=%d",
                   target, n, RoundToNearest(float(n) * GetTickInterval() * 1000.0),
                   g_iCS16FakeDuckFires,
                   (g_cvCS16DuckPop != null && GetConVarBool(g_cvCS16DuckPop)) ? 1 : 0);
    if (g_cvCS16FakeDuck == null || !GetConVarBool(g_cvCS16FakeDuck))
        ReplyToCommand(client, "%s note: cs16movement_fakeduck is 0, so the injection is ignored -- sm_cvar cs16movement_fakeduck 1", CS2U_PREFIX);
    return Plugin_Handled;
}

/* K1 replay trace (docs\35 §12).  Bounded on purpose: this writes one line per
 * tick, so it is armed for a window, never left on. */
public Action CS16_Cmd_Trace(int client, int args)
{
    if (args < 1)
    {
        ReplyToCommand(client, "%s usage: sm_cs16_trace <ticks> [#userid] (1..%d)", CS2U_PREFIX, CS16_TRACE_MAX);
        return Plugin_Handled;
    }

    int target = CS16_ResolveTarget(client, args, 2);
    if (target <= 0)
        return Plugin_Handled;

    char a1[16];
    GetCmdArg(1, a1, sizeof(a1));
    int ticks = StringToInt(a1);
    if (ticks <= 0 || ticks > CS16_TRACE_MAX)
    {
        ReplyToCommand(client, "%s trace ticks must be 1..%d", CS2U_PREFIX, CS16_TRACE_MAX);
        return Plugin_Handled;
    }

    g_iCS16TraceTicks[target] = ticks;
    g_iCS16TraceNum[target] = 0;
    /* Marker: a later replay must be able to tell which block belongs to which
     * arm, otherwise it silently reads an older run (this happened on
     * 2026-12-10 and cost an hour). */
    LogToFile("cs16_trace.log", "K1T-ARM client=%d ticks=%d", target, ticks);
    ReplyToCommand(client, "[CS16] trace client=%d ticks=%d -> cs16_trace.log K1T lines", target, ticks);
    return Plugin_Handled;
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

    float v = (g_cvCS16JumpImpulse != null) ? GetConVarFloat(g_cvCS16JumpImpulse) : 268.328156;
    if (!(v >= 1.0))
    {
        LogMessage("jump_const: jump_impulse %.3f is not usable; nothing written", v);
        return;
    }

    float h = (v * v) / 1600.0;                 /* g = 800 */
    /* Same NaN-refusing form as the scan: an `or` band lets a NaN through, and here it
     * would go straight into StoreToAddress. */
    if (!(h >= 32.0 && h < 64.0))
    {
        LogMessage("jump_const: height %.2f outside the verified band [32,64); nothing written", h);
        return;
    }

    CS16_JumpHeightWrite(h);
    g_fJumpHSteady = h;
    g_bJumpHPatched = true;
    LogMessage("jump_const: height %.2f written for impulse %.3f (listen-host fallback, docs\\72)", h, v);
}

/* docs\73 stage 1: the handle on the resolver, and the reason it exists.
 *
 * GameConfGetAddress() reads the gamedata *Addresses* section only -- never Signatures.
 * Every "signature X did not resolve" log in this project (docs\72 §九, 2026-12-12 22:02)
 * was a missing Addresses entry, not a wrong signature.  So the primitive that stops the
 * next session from guessing is a command that asks the question by hand:
 *
 *   sm_cs16_addr                                   cs16movement / CS16_JumpImpulse_Addr
 *   sm_cs16_addr cs16movement CS16_FullWalkMove    any signature the same file ships
 *   sm_cs16_addr l4d2_cs2feel CTerrorGun::FireBullet
 *
 * It prints the resolved address and the first eight bytes (so "it resolved" can be read
 * as "it resolved to the thing we meant"), then runs the same constant scan the fallback
 * uses.  Read-only: it never writes, and it does not disturb the cached patch target. */
public Action CS16_Cmd_Addr(int client, int args)
{
    char file[64];
    char entry[64];

    if (args >= 1)
        GetCmdArg(1, file, sizeof(file));
    else
        strcopy(file, sizeof(file), "cs16movement");

    if (args >= 2)
        GetCmdArg(2, entry, sizeof(entry));
    else
        strcopy(entry, sizeof(entry), "CS16_JumpImpulse_Addr");

    Handle conf = LoadGameConfigFile(file);
    if (conf == null)
    {
        ReplyToCommand(client, "[CS16] addr: gamedata `%s` not found (addons/sourcemod/gamedata)", file);
        return Plugin_Handled;
    }

    Address addr = GameConfGetAddress(conf, entry);
    CloseHandle(conf);

    if (addr == Address_Null)
    {
        ReplyToCommand(client,
                       "[CS16] addr: %s / %s did not resolve -- GameConfGetAddress reads the Addresses section, not Signatures",
                       file, entry);
        return Plugin_Handled;
    }

    char head[40];
    head[0] = '\0';
    for (int i = 0; i < 8; i++)
    {
        char one[8];
        Format(one, sizeof(one), "%02X", LoadFromAddress(addr + view_as<Address>(i), NumberType_Int8) & 0xFF);
        if (i > 0)
            StrCat(head, sizeof(head), " ");
        StrCat(head, sizeof(head), one);
    }

    ReplyToCommand(client, "[CS16] addr: %s / %s -> %x  bytes %s", file, entry, view_as<int>(addr), head);

    float live = 0.0;
    Address cst = CS16_JumpHeightFindConstant(addr, live);
    if (cst == Address_Null)
    {
        ReplyToCommand(client,
                       "[CS16] addr: no `fld qword [abs]` in [32,64) in the first 0x300 bytes -- not the jump function, or this build moved the constant");
        return Plugin_Handled;
    }

    ReplyToCommand(client, "[CS16] addr: fld qword at %x = %.3f (%s)",
                   view_as<int>(cst), live,
                   (cst == g_aJumpHConst) ? "this is the live patch target" : "candidate");
    return Plugin_Handled;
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

    /* Read the double straight back: "the value is in memory" and "the engine will read
     * it" are different claims, and only the first one is testable from here.  Without
     * this line the 2026-12-12 22:58 mode-1 arm (18.00 -> apex 17.97, i.e. no impulse at
     * all) had no way to tell a bad encode from an engine that read something else. */
    int rbHi = LoadFromAddress(g_aJumpHConst + view_as<Address>(4), NumberType_Int32);
    int rbLo = LoadFromAddress(g_aJumpHConst, NumberType_Int32);
    LogToFile("cs16_trace.log", "POP-CONST wrote h=%.3f readback=%.3f hi=%x lo=%x",
              height, CS16_JumpHeightDecode(rbHi, rbLo), rbHi, rbLo);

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
void CS16_JumpHeightRestoreTick(int client = 0)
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

    /* The engine's own vertical velocity one command after the pop: this is the number
     * that says whether the armed height reached the jump at all (docs\73 stage 4).  The
     * kz `apex` alone cannot tell "no impulse" from "impulse under the un-crouch". */
    float vz = 0.0;
    if (client > 0 && client <= MaxClients && IsClientInGame(client))
    {
        float vel[3];
        GetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);
        vz = vel[2];
    }
    LogToFile("cs16_trace.log", "POP-CONST revert h=%.2f vz=%.2f tk=%d",
              back, vz, GetGameTickCount());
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

    int modeNowConst = (g_cvCS16DuckPopMode != null) ? GetConVarInt(g_cvCS16DuckPopMode) : 0;
    LogToFile("cs16_trace.log", "POP-CONST arm h=%.2f extra=%.2f steady=%.2f mode=%d tk=%d",
              hPop, extraH, g_fJumpHSteady, modeNowConst, GetGameTickCount());
}

/* docs\73 §6.3: what the engine actually used on the pop's OWN tick.
 *
 * The revert line samples one command late, i.e. after at least one gravity step, so it
 * cannot say whether the engine read the armed height and clamped it, or never read it.
 * This reads, while the window is still open (so on the takeoff command itself):
 *   vz     the player's m_vecVelocity[2]
 *   scale  *(CBasePlayer+0x2180 -> +0x48), the factor the engine multiplies into
 *          sqrt(h*1600) (docs\72 §7.1 read that multiply out of the jump function:
 *          `vz = sqrt(57.0 * 1600.0) * scale`).  If scale is not 1.0 on a pop tick, that
 *          alone explains "18.0 in memory, 18.62 out".
 * Read-only, and it never runs outside an open window. */
void CS16_PopConstProbe(int client)
{
    if (!g_bJumpHPopArmed || g_aJumpHConst == Address_Null)
        return;

    float vel[3];
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);

    Address player = GetEntityAddress(client);
    float scale = -1.0;
    if (player != Address_Null)
    {
        Address holder = view_as<Address>(LoadFromAddress(player + view_as<Address>(0x2180), NumberType_Int32));
        if (holder != Address_Null)
            scale = view_as<float>(LoadFromAddress(holder + view_as<Address>(0x48), NumberType_Int32));
    }

    LogToFile("cs16_trace.log", "POP-CONST probe vz=%.2f scale=%.3f armed=%.3f tk=%d",
              vel[2], scale, CS16_JumpHeightDecode(
                  LoadFromAddress(g_aJumpHConst + view_as<Address>(4), NumberType_Int32),
                  LoadFromAddress(g_aJumpHConst, NumberType_Int32)),
              GetGameTickCount());
}
