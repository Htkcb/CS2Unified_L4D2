/**
 * cs16movement_shared.sp -- declarations for the CS 1.6 movement model.
 *
 * See docs/17_cs1.6movement_步骤4_实现计划.md for the file map and the phase
 * plan.  Globals live here (not in cs2u_shared.sp) because this is a local
 * hand-written module (ADR-1) and its footprint must stay auditable separately.
 */

#if defined _cs16movement_shared_included
 #endinput
#endif
#define _cs16movement_shared_included

/* Shared compile-time constants (version macro, model + state enums).  The
 * include is guarded, so both entries including it is safe. */
#include "cs2movement_constants.inc"

#define CS16_MAX_STEAMID     32
#define CS16_MODELS_PATH     "configs/cs2unified/models.cfg"
#define CS16_WEAPONS_PATH    "configs/cs16movement_weapons.cfg"

/* CS16_PHYSICS_READY, the model enum and the switch state machine moved to
 * cs2movement_constants.inc (docs\53 section 7.13): the management layer must
 * speak this vocabulary after the split, and compile-time constants cross that
 * boundary as shared text, not as runtime data. */

/* Option A experiment (docs/20 §7): writing the impulse in OnPlayerRunCmd was
 * measured and REJECTED -- the engine recomputes vertical velocity during its
 * own move, so the value is gone by the takeoff edge.  Kept behind a switch so
 * the experiment is reproducible without shipping a dead write. */
#define CS16_JUMP_VIA_RUNCMD 0


int  g_eCS16Model[MAXPLAYERS + 1];
bool g_bCS16Explicit[MAXPLAYERS + 1];
int  g_iCS16State[MAXPLAYERS + 1];

/* Cached CBasePlayer address per client (review P1-4).  Filled at PutInServer and
 * refreshed on map start / on a cache miss, so the movement-tick pointer -> slot
 * lookup is an integer compare loop with no native calls.  Before this the hook ran
 * MaxClients x (IsClientInGame + GetEntityAddress) natives every tick, for every
 * player, just to find out which slot the pointer belonged to. 0 = unknown. */
int  g_iCS16PlayerAddr[MAXPLAYERS + 1];

/* Per-tick cache: OnPlayerRunCmd stores the command's wish velocity and the
 * buttons, PostThink applies GoldSrc friction/acceleration to the entity
 * velocity (ADR-4: pure maths, no extra detour). */
float g_fCS16Wish[MAXPLAYERS + 1][3];
int   g_iCS16Buttons[MAXPLAYERS + 1];

/* K1 replay trace (docs\35 §12): a bounded per-tick record of the REAL input --
 * the view yaw the runcmd carried, the buttons, and the velocity the module is
 * about to write.  Offline recomputes so far had to assume a uniform view
 * rotation; with this they are fed the sequence that actually happened, which is
 * the only way to tell an actuator artefact from a model one. */
int   g_iCS16TraceTicks[MAXPLAYERS + 1];
int   g_iCS16TraceNum[MAXPLAYERS + 1];
float g_fCS16ViewYaw[MAXPLAYERS + 1];
bool  g_bCS16Moving[MAXPLAYERS + 1];
float g_fCS16LastMax[MAXPLAYERS + 1];

/* Weapon base speed, captured from the engine before this module starts
 * writing.  Reading m_flMaxspeed every tick would read back our own duck
 * multiplication and decay 250 -> 83 -> 27 -> 9 (caught before measuring K9). */
float g_fCS16Base[MAXPLAYERS + 1];

/* Measurement (P2 verification): the server is the only place a speed can be
 * read without trusting the client's HUD.  Peaks are per-client and reset on a
 * model switch or by sm_cs16_stats reset, so K1/K9 read as "this run". */
float g_fCS16Peak[MAXPLAYERS + 1];
float g_fCS16LastSpeed[MAXPLAYERS + 1];
float g_fCS16LastTarget[MAXPLAYERS + 1];
/* docs\81 section 12: the licence value this tick (run target, or the prestrafe
 * headroom while the player is strafing on the ground).  Both licence call sites
 * read it so the two paths cannot disagree. */
float g_fCS16LastLicence[MAXPLAYERS + 1];
int   g_iCS16Tick[MAXPLAYERS + 1];

/* K3 telemetry: speed lost on the exact tick an airborne player touches down.
 * The 16-tick SPEED lines skip that tick, which made a landing look free. */
bool  g_bCS16WasAir[MAXPLAYERS + 1];
float g_fCS16LandDrop[MAXPLAYERS + 1];
int   g_iCS16LandCount[MAXPLAYERS + 1];

/* KZ telemetry (T3.0): one record per jump, so long jump distance, air time and
 * the bhop speed series can be judged instead of guessed.  Takeoff origin is
 * captured on the ground->air edge; the landing edge closes the record. */
bool  g_bCS16PrevGround[MAXPLAYERS + 1];
float g_fCS16JumpFrom[MAXPLAYERS + 1][3];
float g_fCS16JumpTakeSpeed[MAXPLAYERS + 1];
float g_fCS16JumpVz[MAXPLAYERS + 1];
float g_fCS16JumpStartZ[MAXPLAYERS + 1];
float g_fCS16JumpApex[MAXPLAYERS + 1];
float g_fCS16AirZ[MAXPLAYERS + 1];
bool  g_bCS16AirZ[MAXPLAYERS + 1];

/* K4 slope correction + write trace: dz = landing Z - takeoff Z, so the
 * ballistic prediction can account for a sloped test surface; the trace counts
 * the first airborne ticks and prints what was written vs read back. */
float g_fCS16JumpTakeZ[MAXPLAYERS + 1];
float g_fCS16JumpLandZ[MAXPLAYERS + 1];
float g_fCS16JumpDz[MAXPLAYERS + 1];
int   g_iCS16ZTrace[MAXPLAYERS + 1];
bool  g_bCS16JumpPending[MAXPLAYERS + 1];
int   g_iCS16JumpAirTicks[MAXPLAYERS + 1];
float g_fCS16LastJumpLen[MAXPLAYERS + 1];
int   g_iCS16LastJumpAir[MAXPLAYERS + 1];
float g_fCS16LastJumpTake[MAXPLAYERS + 1];
float g_fCS16LastJumpLand[MAXPLAYERS + 1];

/* K1 air channel (docs\34 §7): the speed peak restricted to the AIRBORNE ticks
 * of one jump.  `peak`/`ppeak` are window maxima and cannot tell an air-strafe
 * gain from a ground turn-strafe gain -- that is exactly how K1 came to compare
 * two ground numbers (docs\34 §2/§3).  `airx = airpk - take` is the receipt:
 * airx <= 0 proves the air term was never exercised and the sample is void. */
float g_fCS16JumpAirPeak[MAXPLAYERS + 1];
float g_fCS16LastJumpAirPeak[MAXPLAYERS + 1];
int   g_iCS16JumpCount[MAXPLAYERS + 1];
/* docs\39 §10.4: `len` is measured between two ORIGINS, so its error is a whole
 * number of ticks of running, and "how many ticks the record actually spans" is
 * not the same as `air` (the air counter is reset by every takeoff record, so a
 * second record inside one flight makes it undercount).  Storing both game ticks
 * makes the flight time measurable instead of inferred: the honest delivery
 * figure is (len - endpoints) / ((tk1 - tk0) / tickrate). */
int   g_iCS16JumpTakeTick[MAXPLAYERS + 1];
int   g_iCS16JumpLandTick[MAXPLAYERS + 1];
#define CS16_BHOP_SERIES 8
float g_fCS16BhopSeries[MAXPLAYERS + 1][CS16_BHOP_SERIES];
int   g_iCS16BhopCount[MAXPLAYERS + 1];

/* Telemetry: "the switch is on but nothing happens" must be answerable from
 * sm_cs2u_status without a debug build. */
int  g_iCS16Switches = 0;
int  g_iCS16Fails = 0;
int  g_iCS16DetourHits = 0;      /* our write was overwritten by another layer (D-2) */
int  g_iCS16Writes = 0;

ConVar g_cvCS16Enable = null;
/* docs\80: captured once at install time so the enable-change handler does not add a
 * fifth host probe (verify caps those at four). */
bool g_bCS16Dedicated = false;
ConVar g_cvCS16DefaultModel = null;
ConVar g_cvCS16Accel = null;
ConVar g_cvCS16AirAccel = null;
ConVar g_cvCS16AirCap = null;
ConVar g_cvCS16Friction = null;
ConVar g_cvCS16StopSpeed = null;
ConVar g_cvCS16MaxVelocity = null;
ConVar g_cvCS16JumpSpeed = null;
/* docs\73 §8.7: periodic stats dump (seconds; 0 = off). */
ConVar g_cvCS16StatsEvery = null;

/* docs\73 §8.7: how often an engine crouch cap was refused as a new base (the
 * local-host double-duckmult bug).  Read back by sm_cs16_stats as capref=. */
int g_iCS16BaseCapRefused = 0;
ConVar g_cvCS16DuckMult = null;
ConVar g_cvCS16AirStanding = null;
ConVar g_cvCS16Weapons = null;
ConVar g_cvCS16Debug = null;
/* Engine ceiling written to a cs1.6 client's m_flMaxspeed.  It must sit ABOVE
 * the weapon speed or prestrafe cannot exceed it, and it must never be applied
 * as a global sv_* value: a global cap is what would clamp a Charger's
 * z_charge_max_speed 500.  Per-player write, survivors only. */
ConVar g_cvCS16EngineCap = null;
ConVar g_cvCS16PrestrafeCap = null;

/* P6 edge friction.  CS 1.6 multiplies ground friction when the player is
 * about to walk off a ledge.  The multiplier has a source (docs/13 P6: 2, and
 * the local league cfgs on the reference install carry `edgefriction 2`), but
 * the TRIGGER is an approximation here: a downward probe one body width ahead.
 * Until K8 is measured against the reference client this is UNVERIFIED. */
ConVar g_cvCS16EdgeFriction = null;
int    g_iCS16EdgeTicks[MAXPLAYERS + 1];
/* Probe accounting: "edge=0" can mean three very different things (the branch
 * never runs / the ray always starts solid / the ray always hits).  Counting
 * each outcome is what makes a single run diagnosable. */
int    g_iCS16EdgeProbes[MAXPLAYERS + 1];
int    g_iCS16EdgeHits[MAXPLAYERS + 1];
int    g_iCS16EdgeSolid[MAXPLAYERS + 1];
/* Probes that bailed out because the wish vector was empty: on its own this
 * looks identical to "the ray always hits", so it gets its own counter. */
int    g_iCS16EdgeNoWish[MAXPLAYERS + 1];

/* Test-only forced wish (ROOT command sm_cs16_forcewish).  The keyboard cannot
 * be delivered reliably on this host (letters are eaten by the IME), so the
 * tick path is exercised by injecting a wish vector for a bounded number of
 * ticks.  Default 0 = never active; it is a measurement hook, not a feature.
 * 1.0.23: the bound is enforced by the command, not trusted from its argument. */
#define CS16_FORCEWISH_MAX_TICKS 600
float  g_fCS16ForceWish[MAXPLAYERS + 1][3];
int    g_iCS16ForceTicks[MAXPLAYERS + 1];
/* Index inside the armed window, for the per-tick FTICK telemetry (1.0.26, K8). */
int    g_iCS16ForceTickNum[MAXPLAYERS + 1];

/* K4 (docs\20 §11): the engine's own survivor impulse, sqrt(57.0 * 1600.0).
 * A post detour on the function that writes it replaces this with the CS 1.6
 * value from cs16movement_jump_impulse, because the engine recomputes the
 * vertical velocity during its move (a PostThink/runcmd write is discarded --
 * measured 2026-12-02, docs\20 §7).  The compare uses a small tolerance because
 * the double-to-float rounding of sqrt(91200) is not exactly the constant. */
#define CS16_ENGINE_JUMP_IMPULSE 301.98468
#define CS16_JUMP_COMPARE_EPS    1.5

/* Jump arming (docs\31 C-2).  The detour below must only rewrite an impulse it
 * can prove is a jump.  "vz >= 200" was that proof for one release and it also
 * matched ramps, ladders, teleporters and any other upward write, so the proof
 * is now the input itself: OnPlayerRunCmd clears this every tick and sets it
 * when it sees IN_JUMP with FL_ONGROUND.  The flag lives exactly one tick, and
 * the detour clears it once used, so neither ordering nor a stale bit can make
 * a non-jump write look like a takeoff. */
bool  g_bCS16JumpArmed[MAXPLAYERS + 1];

/* ---- duck intent and the half-duck release lift (1.0.45, docs\61 P2) ------
 *
 * Why the button and not the flag: L4D2 sets FL_DUCKING / m_bDucked on the JUMP
 * tick even from a standing start, so the flag answers "is the engine treating me
 * as low right now", not "is the player holding duck".  CS 1.6's duck-jump family
 * (CJ / MCJ and the half-duck lift below) is defined on the PLAYER's edge, so the
 * model keeps its own copy, fed from IN_DUCK in OnPlayerRunCmd.
 *
 * L4D2 does expose the CS-family duck state machine -- m_bDucked / m_bDucking /
 * m_bInDuckJump / m_nDuckTimeMsecs / m_nDuckJumpTimeMsecs are all in
 * cs2u_netprops.txt -- which is why the "not fully ducked" test can read the real
 * progress instead of guessing from tick counts. */
bool  g_bCS16DuckHeld[MAXPLAYERS + 1];
int   g_iCS16DuckStartTick[MAXPLAYERS + 1];      /* tick the last press edge landed */
float g_fCS16DuckLiftLast[MAXPLAYERS + 1];       /* u actually lifted, for telemetry */
int   g_iCS16DuckSlides[MAXPLAYERS + 1];         /* lifts applied */
int   g_iCS16DuckPartialReleases[MAXPLAYERS + 1];/* releases seen while not fully ducked */
/* Tick of the last half-duck release, and how many jumps consumed it.  The jump
 * impulse is the ONLY vertical write that survives L4D2 (measured twice: an origin
 * teleport and a bare vz write are both erased), so the lift is delivered by
 * boosting that impulse -- which is also closer to what a count jump IS. */
int   g_iCS16DuckReleaseTick[MAXPLAYERS + 1];
int   g_iCS16DuckBoosts[MAXPLAYERS + 1];
/* In-air counts (docs\61 P2 step 2): a half-duck released while AIRBORNE cannot
 * lift the player -- measured, no server-side vertical write outside the jump
 * detour survives -- so it is banked instead and paid at the next takeoff.  That
 * is the stacking half of MCJ: count in the air, land, jump with the counts on
 * top.  Capped so a stuck key cannot buy arbitrary height.
 *
 * The TRUE in-air lift (a mid-flight rise) needs a verified mv pointer inside
 * CPlayerMove::SetupMove; docs\38's lesson is explicit that CGameMovement and
 * CPlayerMove share offsets by coincidence, not by layout, so that one is a
 * separate piece of work, not a guess to make here. */
int   g_iCS16DuckAirCounts[MAXPLAYERS + 1];
int   g_iCS16DuckAirSpent[MAXPLAYERS + 1];
#define CS16_DUCK_AIR_MAX 8
#define CS16_DUCK_COUNT_WINDOW 8   /* ticks (~125 ms at 64 Hz) between release and jump */
int   g_iCS16DuckFullReleases[MAXPLAYERS + 1];   /* releases after a finished duck */

ConVar g_cvCS16AirDuck = null;
ConVar g_cvCS16DuckAir = null;
ConVar g_cvCS16DuckFullMs = null;
ConVar g_cvCS16DuckSlide = null;
ConVar g_cvCS16DuckLift = null;

/* Measurement knob for the engine's own per-tick friction (docs\31 C-1).
 * Deliberately NOT a managed parameter: 0 = shipped behaviour. */
ConVar g_cvCS16EngineFriction = null;

/* Experimental velocity delivery (docs\31 §8.7d): the movement integrates
 * CMoveData+0x40, so a pre-hook on CGameMovement::Friction rewrites that field
 * with the model's value before friction/acceleration read it.  0 = off, which
 * is the shipped behaviour: PostThink still writes the entity prop and the
 * player still moves at the engine's speed. */
ConVar g_cvCS16VelHook = null;
DynamicDetour g_hCS16FricDetour = null;
int   g_iCS16FricWrites = 0;
/* docs\39 §4.3: how many pre-hook writes used the CURRENT tick's model value
 * instead of last tick's.  0 means the engine step always arrives before the
 * model's own think, which makes the hand-over a no-op and says so out loud. */
int   g_iCS16PreFreshWrites = 0;
/* Incremented on every ENTRY to the velocity hook, before any gating, so a zero
 * here proves the engine never calls the hooked function (docs\31 §8.7d). */
int   g_iCS16FricSeen = 0;
int   g_iCS16FricThis = 0;
int   g_iCS16FricCli  = 0;

/* Delivery servo (docs\31 §8.7f).
 *
 * The pre-hook writes the model velocity into CMoveData+0x40, and the SAME tick
 * then runs the engine's friction and acceleration over it before integrating
 * the position.  The write is therefore not the movement the player gets:
 * measured 2026-12-09, writing 60 produced 73.5 u/s of path and writing 250
 * produced 222.5.  q below is the engine's realised factor, learned from the
 * only quantity that actually matters -- how far the player moved -- and the
 * write is pre-scaled by 1/q so that q*(gain*v) == v.
 *
 * Learned, not derived: f and the accelerate term both depend on wishspeed,
 * maxspeed, surface friction, duck state and frametime, and reproducing them
 * analytically would be a second movement implementation to keep in sync with
 * the engine's.  A one-tick-delayed ratio cannot drift out of sync. */
/* Per-slot vtable probe switch (docs\31 §8.7f.2). */
ConVar g_cvCS16VtProbe = null;
ConVar g_cvCS16VelServo = null;
ConVar g_cvCS16VelGain  = null;

/* P-A (docs\62 §三): vertical write probe on the move itself.  Declared here
 * because the command handler (cs16movement.sp) is included before the physics
 * file that uses them. */
ConVar g_cvCS16MvLift  = null;
ConVar g_cvCS16MvLiftH = null;

/* B-1 (docs\66 §五): can a SERVER-INJECTED IN_JUMP reach the engine's jump
 * function?  docs\65 §3.3 measured that the server cannot lift a player by any
 * write it tried, and docs\66 closed the last candidate (the move's own vertical
 * fields).  What is left is the one write point that IS proven: the jump
 * function's post detour -- which needs a real `IN_JUMP` in the command.  So the
 * question becomes whether OR-ing the bit into `buttons` in OnPlayerRunCmd makes
 * the engine treat it as a press, or whether the engine reads the command it
 * built before SourceMod touched it.  That is measured, never assumed. */
ConVar g_cvCS16FakeJump = null;
int    g_iCS16FakeJump[MAXPLAYERS + 1];
int    g_iCS16FakeJumpFires = 0;

/* P-B needs the other half of the same capability: a keyboard-free crouch tap.
 * The duck pop is defined by a RELEASE edge (docs\62 §1.1), so a test that can
 * only press the button proves nothing.  This injects IN_DUCK for N commands and
 * then stops -- the release edge is then produced by the engine's own command
 * stream, exactly as it would be for a human letting go. */
ConVar g_cvCS16FakeDuck = null;
int    g_iCS16FakeDuck[MAXPLAYERS + 1];
int    g_iCS16FakeDuckFires = 0;
/* 2026-12-14: auto-pop in modes 0/2 is a direct landing-tick IN_JUMP with the duck
 * key still held (the synthetic duck press-release cycle cost ~22 ticks of ground
 * time and was rejected).  True = this pop is that direct held-duck jump, so the
 * height channel credits the engine's un-crouch with CS16_POP_NATIVE instead of
 * treating it as a release-edge pop.  Consumed once by the detour / PopConstArm. */
bool   g_bCS16PopDirect[MAXPLAYERS + 1];

/* P-E follow-up (docs\66 §5.4.3): the HORIZONTAL half could not be measured
 * because sm_cs16_forcewish writes the model's wish, not the command's movement
 * buttons -- the engine then treats the player as having no input and friction
 * drags them to ~36 u/s (measured: speed=250 vs dsp=36 on the same tick).
 *
 * So drive it the way B-1 drove the jump: press the actual button.  IN_FORWARD
 * makes the ENGINE build the wish from the player's own view angles, which is
 * exactly the path a human uses.  Direction is therefore whatever the player is
 * looking at -- fine for "does it move at full speed", and the reason this is a
 * measurement primitive rather than a steering API. */
ConVar g_cvCS16FakeMove = null;
int    g_iCS16FakeMove[MAXPLAYERS + 1];
int    g_iCS16FakeMoveFires = 0;

/* P-B measured baseline (docs\66 §5.2): a takeoff from a half-duck release
 * lifts the player by ~16.5 u BEFORE any impulse of ours, because the engine
 * un-crouches the hull on the takeoff tick (hull 72 - 54 = 18, minus the trace
 * slack).  So `duck_pop_h` is a TOTAL height: the impulse only pays for the
 * difference.  Without this the same cvar delivered 37 u when it said 18 --
 * measured 2026-12-12, twice, on the bed. */
#define CS16_POP_NATIVE 17.2

/* P-B (docs\66 §5.1 answered the question: the engine DOES act on the injected
 * button, and the takeoff impulse is ours to write).  So the CS 1.6 double duck
 * becomes: a ground half-duck release requests a pop; the request is delivered
 * as an injected IN_JUMP; the jump detour answers it with sqrt(2gh) instead of
 * the jump impulse; and the takeoff is NOT booked as a jump.
 *
 * Four flags, because each answers a different question and conflation is what
 * made the earlier attempt unreadable:
 *   Request -- the release happened, nothing has been pressed yet
 *   Jump    -- this command's IN_JUMP came from us, so the detour owes it a pop
 *   Air     -- the current air phase was opened by a pop (so landing must not
 *              publish the PREVIOUS jump's numbers as if this pop flew them)
 *   the three counters are the only summary an operator needs. */
ConVar g_cvCS16DuckPop  = null;
ConVar g_cvCS16DuckPopH = null;
ConVar g_cvCS16PopNative = null;
/* Which pop: 0 = DISPLACEMENT (the engine's un-crouch lifts ~17 u and the impulse
 * pays only the difference -- 18 u total, 0.25 s airtime, the value that was
 * acceptance-tested), 1 = VELOCITY (the impulse pays the whole height -- ~37 u,
 * 0.52 s airtime, the shape CS 1.6 has and the airtime MCJ needs).  Owner's call
 * 2026-12-12: both live, switchable from the cs1.6 page. */
/* JUMP BUFFER (docs\66 §5.9, owner 2026-12-12): widen the LANDING side of the
 * jump timing, which is what a bhop chain actually eats.
 *
 * Chain jumping is "press jump on the landing tick".  One tick early and the
 * engine has no FL_ONGROUND so the press is discarded; one tick late and ground
 * friction has already taken the speed the jump was meant to keep.  A human
 * cannot hit a 1-tick window, so the chain breaks on timing rather than skill.
 *
 * With buffer > 0 the server remembers a jump press made in the air (on the
 * PRESS EDGE -- holding the key does not re-arm it) and fires it on the first
 * grounded command inside the window.  Friction is skipped on that command,
 * because it exists only to hand the player the jump they already asked for.
 *
 * This is the opposite direction from a coyote window (jump a little late after
 * walking off): buffer is "jump a little early before landing".  bhop needs the
 * second one, and the owner was explicit about it. */
/* docs\72: allow the cs16 detours on a non-dedicated (listen) host.  The client build
 * rejects the jump post-hook's declared return type, and DHooks' refusal is a process
 * kill, not an error code -- so the switch exists and defaults to 0 there. */
ConVar g_cvCS16ListenDetours = null;
ConVar g_cvCS16JumpBuffer = null;
int    g_iCS16JumpBufTick[MAXPLAYERS + 1];
int    g_iCS16PrevButtons[MAXPLAYERS + 1];
bool   g_bCS16BufferJump[MAXPLAYERS + 1];
int    g_iCS16BufferFires = 0;

ConVar g_cvCS16DuckPopMode = null;
int    g_iCS16PopNoFricTicks[MAXPLAYERS + 1];

/* AUTO-POP (docs\66 §5.7): press the pop on the LANDING TICK, from the server.
 *
 * Why this exists: a client script cannot do it.  The pop needs a crouch edge
 * (70 ms press+release) and every one of those milliseconds is ground time where
 * friction eats what P-D just saved -- measured: land 256.3, next take 250.7.
 * The server CAN do it because B-1 proved the engine honours an injected
 * IN_JUMP, and the landing tick is known exactly.  Off by default; this is the
 * "assist" kind of a local-assistance, not shipped behaviour. */
ConVar g_cvCS16DuckPopAuto = null;
/* HOLD-AUTO-POP (docs\71, the owner's `docs\65 §6.4b` form of the same primitive).
 *
 * pop_auto presses for EVERYONE on every landing, which is why it never entered the
 * menu: a server that does that to its players is not assisting, it is playing.  This
 * one asks the player first -- the request is only raised when that client's own duck
 * key is DOWN at the landing tick, and the delivery re-checks the same key one command
 * later, so releasing the key during the flight cancels it.  One cvar, per-player
 * effect: that is the difference the local page's "personal" group is about.
 *
 * Still off by default and still requires cs16movement_duck_pop 1 (the pop itself). */
ConVar g_cvCS16DuckPopHold = null;
/* HOLD-JUMP AUTO BHOP (docs\71 §A): the other half of the pair the owner asked for.
 *
 * What it does that cs16movement_jump_buffer does NOT: the buffer is edge-triggered
 * on purpose (holding the key must not re-arm it, or every landing becomes an
 * automatic hop and the technique disappears).  This pair IS that automatic hop --
 * it is a switch, off by default, and it exists in the two scopes the menu page
 * names:
 *     cs16movement_bhop_hold  个人: only for the client whose OWN IN_JUMP is down
 *     cs16movement_bhop_auto  全服: for every cs1.6 client, no key needed
 * Same landing-tick machinery as the duck pop: raise at the landing, answer on the
 * next command, and skip that command's friction (the ground tick exists only to
 * hand the player the jump the assist promised). */
ConVar g_cvCS16BhopHold = null;
ConVar g_cvCS16BhopAuto = null;
/* The press must be an EDGE (measured 2026-12-12 19:4x, docs\71 §5.3): the engine
 * ignores IN_JUMP that was already down on the previous command, so OR-ing it into a
 * command while the player holds the key changes nothing -- the assist fired 4 times
 * and the player never left the ground.  A held key therefore needs one command with
 * the bit CLEARED first; 2 = "release on this command", 1 = "press on the next". */
int    g_iCS16BhopEdge[MAXPLAYERS + 1];
int    g_iCS16BhopSrc[MAXPLAYERS + 1];     /* 0 none / 1 auto (all) / 2 own key */
int    g_iCS16BhopFires = 0;
int    g_iCS16BhopHoldFires[MAXPLAYERS + 1];
bool   g_bCS16AutoPopRequest[MAXPLAYERS + 1];
/* WHO asked for the pending pop: 0 = nobody, 1 = pop_auto (applies to all), 2 = the
 * player's own duck key.  Tracked per client because the delivery must know whether
 * holding the key is still a precondition (2) or irrelevant (1). */
int    g_iCS16AutoPopSrc[MAXPLAYERS + 1];
int    g_iCS16AutoPopFires[MAXPLAYERS + 1];
bool   g_bCS16PopRequest[MAXPLAYERS + 1];
bool   g_bCS16PopJump[MAXPLAYERS + 1];
bool   g_bCS16PopAir[MAXPLAYERS + 1];
/* The pop's own height reference.  It cannot borrow the jump record's start Z:
 * a pop opens no record, so that field still holds the PREVIOUS jump's takeoff
 * and the apex would be measured from the wrong ground.  18 u is the claim, so
 * the instrument has to measure 18 u. */
float  g_fCS16PopTakeZ[MAXPLAYERS + 1];
float  g_fCS16PopApex[MAXPLAYERS + 1];
int    g_iCS16PopFires = 0;
int    g_iCS16PopJumps = 0;
int    g_iCS16PopLands = 0;

/* CJ / DCJ / MCJ count (docs\62 §1.5).  The authority is explicit that these
 * names are defined by the number of GROUND duck pops made BEFORE the takeoff --
 * UQJumpstats counts "ducks", not height -- so the model has to carry a run
 * counter across pops and let the takeoff consume it.  A run that went stale
 * (the player walked away between the pops and the jump) must not be inherited:
 * KZ stats never carry a duck across a walk, and inheriting one would inflate
 * every MCJ that follows a normal jump. */
ConVar g_cvCS16DuckCountWindow = null;
int    g_iCS16DuckRun[MAXPLAYERS + 1];      /* pops since the last real takeoff */
float  g_fCS16LastPopTime[MAXPLAYERS + 1];
int    g_iCS16JumpDucks[MAXPLAYERS + 1];    /* ducks the LAST takeoff consumed */
int    g_iCS16JumpKind[MAXPLAYERS + 1];     /* 0 NJ / 1 CJ / 2 DCJ / 3 MCJ */

/* P-C (docs\66 §5.3): CS 1.6's second half of the double duck -- "crouch again
 * in the air" takes the 18 u to 36.  The mechanism is NOT a second takeoff (the
 * engine refuses a jump in the air); what it can be is a hull change, because
 * un-crouching moves the origin.  So the experiment is: after a pop, press duck
 * for a few commands while airborne and see whether the apex moves.  Two knobs
 * and two per-client counters, all default off. */
ConVar g_cvCS16DuckPopAir = null;
ConVar g_cvCS16DuckPopAirTicks = null;
/* docs\73 §8.16: per-tick air probe (model self-report vs the engine's m_vecVelocity). */
ConVar g_cvCS16AirProbe = null;
/* docs\73 section 8.20: per-tick SPEED probe (ground included).  The 1 Hz stats dump
 * cannot see a friction stop (250 -> 0 in ~0.25 s at friction 4), so the decay has to
 * be sampled per tick. */
ConVar g_cvCS16SpeedProbe = null;
/* docs\73 section 8.17: air PATH length per jump.  len/tdt is an ENDPOINT rate, so a
 * strafing flight (a curve) reports LESS than it flew -- that made an earlier round
 * read "the cap does nothing".  Path length is accumulated per tick from origins. */
float g_fCS16JumpAirPath[MAXPLAYERS + 1];
float g_fCS16LastJumpAirPath[MAXPLAYERS + 1];
float g_fCS16AirPathFrom[MAXPLAYERS + 1][3];
int    g_iCS16PopAirDelay[MAXPLAYERS + 1];
int    g_iCS16PopAirHold[MAXPLAYERS + 1];
bool   g_bCS16PopAirDucked[MAXPLAYERS + 1];
int    g_iCS16PopAirFires = 0;
int    g_iCS16PopAirRels = 0;

float  g_fCS16VelQ[MAXPLAYERS + 1];       /* EMA of the engine's realised factor */
float  g_fCS16VelGainCur[MAXPLAYERS + 1]; /* gain actually used last write */
float  g_fCS16VelWrote[MAXPLAYERS + 1];   /* horizontal speed written last tick */
float  g_fCS16VelDsp[MAXPLAYERS + 1];     /* horizontal displacement speed seen */
float  g_fCS16VelPos[MAXPLAYERS + 1][3];  /* CMoveData origin at the last entry */
bool   g_bCS16VelPosValid[MAXPLAYERS + 1];
int    g_iCS16VelServoTicks = 0;
/* Samples rejected because the realised displacement did not move while the
 * write did: the engine clamped, so the ratio is not a friction factor. */
int    g_iCS16VelSat = 0;
/* Consecutive settled ticks in which the player did not get the speed the model
 * asked for; 16 in a row ends a "the engine is clamping" episode. */
int    g_iCS16VelMissRun[MAXPLAYERS + 1];

ConVar g_cvCS16JumpImpulse = null;
DynamicDetour g_hCS16JumpDetour = null;
bool  g_bCS16JumpHookReady = false;
int   g_iCS16JumpWrites = 0;
int   g_iCS16JumpLogged = 0;
int   g_iCS16JumpSkipped = 0;

/* classname -> cs1.6 weapon speed (configs/cs16movement_weapons.cfg). */
StringMap g_hCS16Weapons = null;

/* Test-bed anchor: recorded with sm_cs16_anchor, restored by sm_cs16_reset so
 * every measurement starts from the same spot (a run that reaches the end of
 * the road measures the map, not the model). */
float g_fCS16LastVel[MAXPLAYERS + 1][3];
/* Set once PostThink has produced a velocity for this client: the friction
 * pre-hook only pushes a value that the model actually computed. */
bool  g_bCS16VelValid[MAXPLAYERS + 1];
/* Q1 (docs\39): how often each layer actually runs.  PostThink is driven once per
 * client command; the FullWalkMove pre-hook is whatever the engine does per step.
 * Counting both against the game tick is what decides whether the write-back can
 * move into that pre-hook, so nothing in the next round has to rest on a guess.
 * Read with `sm_cs16_callrate` (two calls bracket the window). */
int   g_iCS16PreCalls[MAXPLAYERS + 1];
int   g_iCS16PostCalls[MAXPLAYERS + 1];

/* docs\39 §4 -- the write-back moves to the per-usercmd pre-hook, so the physics
 * step is allowed to be once per game tick.
 *
 * Q1 measured PostThink at 1.000 calls/tick on a driven client, but the landing
 * is UNEVEN: some ticks carry two calls and some carry none (44 calls over a
 * 44-tick span, 39 distinct ticks).  Dropping the extra call on its own
 * shortened the flight by 11 % and K4 read 191 u instead of 175, because the
 * same-tick second call is the one that pulls the engine's own drift back onto
 * the model.  So the two frequencies are separated:
 *
 *   want      -- the model's result for wantTick, so the pre-hook can write the
 *                CURRENT tick's value instead of "whatever last tick produced";
 *   lastPhysTick -- the tick the integration last ran on; a second call in the
 *                same tick only re-asserts (g_iCS16RepeatTicks counts it);
 *   a tick that had NO call is paid for by a dt MULTIPLIER, not dropped, so
 *                sum(dt) keeps pace with the wall clock. */
float g_fCS16Want[MAXPLAYERS + 1][3];
int   g_iCS16WantTick[MAXPLAYERS + 1];
bool  g_bCS16WantValid[MAXPLAYERS + 1];
int   g_iCS16LastPhysTick[MAXPLAYERS + 1];
int   g_iCS16PhysTicks[MAXPLAYERS + 1];
int   g_iCS16RepeatTicks[MAXPLAYERS + 1];
int   g_iCS16GapTicks[MAXPLAYERS + 1];

/* A gap larger than this is not a missed tick but a spawn, a teleport or a model
 * switch; integrating it would apply seconds of friction in one step. */
#define CS16_MAX_TICK_GAP 4
float g_fCS16AnchorPos[MAXPLAYERS + 1][3];
float g_fCS16AnchorAng[MAXPLAYERS + 1][3];
bool  g_bCS16Anchor[MAXPLAYERS + 1];

/* Position channel (docs\31 C-1).  The per-tick horizontal "speed" this module
 * reports is the value it WROTE, so it cannot prove the player moved: the
 * engine integrated the position with its own friction and acceleration in the
 * same tick.  dsp = |origin - lastOrigin| / dt is the only figure a cross-engine
 * comparison may use; g_fCS16PosPeak keeps its run maximum so sm_cs16_stats can
 * print it next to the reported peak and the two can be compared directly. */
float g_fCS16LastOrigin[MAXPLAYERS + 1][3];
/* When the position channel last sampled this client, in game time: the frame
 * callback is NOT the tick, so the interval has to be measured (docs\31 8.7i). */
float g_fCS16LastSample[MAXPLAYERS + 1];
float  g_fCS16ParityNext[MAXPLAYERS + 1];
bool  g_bCS16OriginValid[MAXPLAYERS + 1];
float g_fCS16PosPeak[MAXPLAYERS + 1];

/* The position channel must sample ONCE PER SERVER FRAME, not once per
 * PostThink call.  Measured 2026-12-09 19:17: PostThink runs 1.1-2.0 times per
 * frame, the engine only refreshes the origin cache at the frame boundary, so
 * the extra calls saw the SAME origin and logged dsp=0 (a whole 1.5 s run showed
 * dsp=0.00 on every line while the player covered 358 u).  The fix is not a
 * dedupe key but a different call site: CS16_OnGameFrame() samples once per
 * frame, dispatched from the entry plugin's OnGameFrame. */

/* Per-frame snapshot for the FTICK line.  The trace moved to OnGameFrame (one
 * sample per frame, docs\31 C-1) but the fields it prints -- edge multiplier,
 * ground, duck, engine ceiling -- are decided inside PostThink, so PostThink
 * stashes them here and the frame handler prints what the last tick decided. */
float g_fCS16LastEdge[MAXPLAYERS + 1];
int   g_iCS16LastGround[MAXPLAYERS + 1];
int   g_iCS16LastDuck[MAXPLAYERS + 1];

/* SteamID -> CS16_MODEL_*; null until CS16_ModelsInit(). */
StringMap g_hCS16Table = null;
