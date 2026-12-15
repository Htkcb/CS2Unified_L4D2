/**
 * cs16movement_physics.sp -- GoldSrc movement maths (docs/13 P1-P7, P13, P15).
 *
 * ADR-4: no new DHooks detour.  The engine moves the player first; PostThink
 * then re-derives the horizontal velocity with GoldSrc friction/acceleration
 * and writes m_flMaxspeed for the next tick.  That is one correction per frame
 * ("engine value -> target value"), not the engine's own path -- the accuracy
 * ceiling is explicitly UNVERIFIED (docs/13 R1) until K1-K3 are measured.
 *
 * Order inside one tick:
 *   OnPlayerRunCmd : cache the command's wish velocity + buttons, nothing else
 *   engine         : L4D2 movement (cs2movement is *not* called for cs1.6 clients)
 *   PostThink      : friction -> accelerate (ground) | air accelerate (air),
 *                    clamp to maxvelocity, write m_flMaxspeed
 *   player_jump    : velocity.z = jumpspeed (268.328, decision D-3)
 */

#if defined _cs16movement_physics_included
 #endinput
#endif
#define _cs16movement_physics_included

/**
 * Drop only the "what we wrote last tick" cache, keeping the measurement
 * counters.
 *
 * Why this exists (1.0.23): the PostThink write path REBUILDS the horizontal
 * velocity from g_fCS16LastVel instead of reading the engine's value, so a
 * cached value must never outlive the state that produced it.  Two reachable
 * cases did exactly that:
 *   - the client dies while running: the module stops writing (the takeover
 *     gate fails), the cache keeps the death velocity, and the first tick after
 *     respawn wrote that velocity back onto the fresh body;
 *   - a changelevel reuses the client slot: OnMapStart re-hydrates the model but
 *     nothing cleared the pre-level velocity.
 * Both are one-shot glitches, but they move the player without any input, which
 * is the one thing a movement model must never do.
 */
/**
 * Resolve the CBasePlayer pointer a movement detour hands back to a client index.
 *
 * Review P1-4: the friction pre-hook used to run, on EVERY movement tick and for
 * EVERY player, `for i in 1..MaxClients: IsClientInGame(i) && GetEntityAddress(i)`
 * -- up to 2 x MaxClients native calls per invocation just to map a pointer to a
 * slot.  Now the first pass compares integers against g_iCS16PlayerAddr[], which is
 * filled at PutInServer and refreshed on map start, so the hot path crosses no
 * native boundary at all.
 *
 * A miss (address changed, or a client that connected while the cache was cold) falls
 * back to ONE pass of GetEntityAddress that repairs the cache on the way, so the next
 * tick is cheap again.  0 in the cache means "unknown", never a valid address.
 */
stock int CS16_ClientFromPlayerAddress(Address playerAddr)
{
    if (playerAddr == Address_Null)
        return 0;
    int want = view_as<int>(playerAddr);

    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iCS16PlayerAddr[i] == want)
            return i;
    }

    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i))
            continue;
        int addr = view_as<int>(GetEntityAddress(i));
        if (addr == 0)
            continue;
        g_iCS16PlayerAddr[i] = addr;      /* repair: the next call is integer-only */
        if (addr == want)
            return i;
    }
    return 0;
}

void CS16_ClearLastVelocity(int client)
{
    if (client < 1 || client > MaxClients)
        return;
    g_fCS16LastVel[client][0] = 0.0;
    g_fCS16LastVel[client][1] = 0.0;
    g_fCS16LastVel[client][2] = 0.0;
    g_fCS16LastMax[client] = 0.0;
    g_bCS16JumpPending[client] = false;
    /* The position channel must not carry a sample across a teleport, a
     * respawn or a model switch: the first dsp after one is a spike. */
    g_bCS16OriginValid[client] = false;
    g_bCS16VelValid[client] = false;
    g_bCS16JumpArmed[client] = false;
    /* The delivery servo must not carry a displacement sample across the
     * teleport that a spawn/respawn implies: the first delta would be a jump,
     * not motion, and it would corrupt q.  q itself is a property of the engine
     * configuration and survives.
     * (docs\31 搂8.7f) */
    g_bCS16VelPosValid[client] = false;
    g_fCS16VelWrote[client] = 0.0;
    g_fCS16VelDsp[client] = 0.0;
    /* docs\39 §4: the handed-over value belongs to the body that produced it.
     * lastPhysTick goes to 0 so the next call is a full step with gap=1 -- a
     * respawn must not be integrated as "N ticks of missing physics". */
    g_bCS16WantValid[client] = false;
    g_iCS16WantTick[client] = 0;
    g_iCS16LastPhysTick[client] = 0;
    g_fCS16Want[client][0] = 0.0;
    g_fCS16Want[client][1] = 0.0;
    g_fCS16Want[client][2] = 0.0;
}

void CS16_PhysicsReset(int client)
{
    g_fCS16Wish[client][0] = 0.0;
    g_fCS16Wish[client][1] = 0.0;
    g_fCS16Wish[client][2] = 0.0;
    g_iCS16Buttons[client] = 0;
    /* Duck state belongs to the body, not to the client slot: a stale "duck held"
     * or a pending lift must never survive a respawn (the same rule the velocity
     * cache follows). */
    g_bCS16DuckHeld[client] = false;
    g_iCS16DuckStartTick[client] = 0;
    g_fCS16DuckLiftLast[client] = 0.0;
    g_iCS16DuckSlides[client] = 0;
    g_iCS16DuckPartialReleases[client] = 0;
    g_iCS16DuckFullReleases[client] = 0;
    g_iCS16DuckReleaseTick[client] = 0;
    g_iCS16DuckBoosts[client] = 0;
    g_iCS16DuckAirCounts[client] = 0;
    g_iCS16DuckAirSpent[client] = 0;
    g_bCS16Moving[client] = false;
    g_fCS16LastVel[client][0] = 0.0;
    g_fCS16LastVel[client][1] = 0.0;
    g_fCS16LastVel[client][2] = 0.0;
    g_fCS16LastMax[client] = 0.0;
    g_fCS16Base[client] = 0.0;
    g_fCS16Peak[client] = 0.0;
    g_fCS16LastSpeed[client] = 0.0;
    g_fCS16LastTarget[client] = 0.0;
    g_iCS16Tick[client] = 0;
    g_iCS16EdgeTicks[client] = 0;
    g_iCS16EdgeProbes[client] = 0;
    g_iCS16EdgeHits[client] = 0;
    g_iCS16EdgeSolid[client] = 0;
    g_iCS16EdgeNoWish[client] = 0;
    g_bCS16WasAir[client] = false;
    g_fCS16LandDrop[client] = 0.0;
    g_iCS16LandCount[client] = 0;
    /* P-B (docs\66): a respawn must not inherit a pop that was mid-flight, or the
     * next landing would be classified by the previous life's air phase. */
    g_bCS16PopRequest[client] = false;
    g_bCS16PopJump[client] = false;
    g_bCS16PopAir[client] = false;
    g_fCS16PopTakeZ[client] = 0.0;
    g_fCS16PopApex[client] = 0.0;
    g_iCS16PopAirDelay[client] = 0;
    g_iCS16PopAirHold[client] = 0;
    g_bCS16PopAirDucked[client] = false;
    g_iCS16DuckRun[client] = 0;
    g_iCS16JumpBufTick[client] = 0;
    g_iCS16PrevButtons[client] = 0;
    g_bCS16BufferJump[client] = false;
    g_bCS16AutoPopRequest[client] = false;
    g_iCS16AutoPopSrc[client] = 0;
    g_bCS16PopDirect[client] = false;
    g_iCS16BhopEdge[client] = 0;
    g_iCS16BhopSrc[client] = 0;
    g_iCS16BhopHoldFires[client] = 0;
    /* 1.0.75 (player-release): the cs2-model mirror state follows the body too. */
    CS16_BhopAssistReset(client);
    g_iCS16AutoPopFires[client] = 0;
    g_fCS16LastPopTime[client] = 0.0;
    g_iCS16JumpDucks[client] = 0;
    g_iCS16JumpKind[client] = 0;
    g_fCS16PosPeak[client] = 0.0;
    g_fCS16LastOrigin[client][0] = 0.0;
    g_fCS16LastOrigin[client][1] = 0.0;
    g_fCS16LastOrigin[client][2] = 0.0;
    g_bCS16OriginValid[client] = false;
    g_bCS16PrevGround[client] = true;
    g_iCS16JumpAirTicks[client] = 0;
    g_fCS16JumpVz[client] = 0.0;
    g_bCS16JumpPending[client] = false;
    g_fCS16JumpApex[client] = 0.0;
    g_bCS16AirZ[client] = false;
    g_fCS16AirZ[client] = 0.0;
    g_fCS16LastJumpLen[client] = 0.0;
    g_iCS16LastJumpAir[client] = 0;
    g_fCS16LastJumpTake[client] = 0.0;
    g_fCS16LastJumpLand[client] = 0.0;
    g_fCS16JumpAirPeak[client] = 0.0;
    g_fCS16LastJumpAirPeak[client] = 0.0;
    g_iCS16JumpCount[client] = 0;
    g_iCS16BhopCount[client] = 0;
    for (int k = 0; k < CS16_BHOP_SERIES; k++)
        g_fCS16BhopSeries[client][k] = 0.0;

    /* A model switch restarts the delivery servo from neutral: the value it
     * learned belongs to whoever was driving before. (docs\31 搂8.7f) */
    g_fCS16VelQ[client] = 1.0;
    g_fCS16VelGainCur[client] = 1.0;
    g_fCS16VelWrote[client] = 0.0;
    g_fCS16VelDsp[client] = 0.0;
    g_bCS16VelPosValid[client] = false;
}


/* One gate for every write: team, life, model, state.  The team test reuses the
 * movement module's predicate on purpose (docs/12 搂2.2). */
bool CS16_ShouldTakeOver(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return false;
    if (g_iCS16State[client] != CS16_STATE_IDLE)
        return false;
    if (!CS16_ModelAvailable())
        return false;
    if (g_eCS16Model[client] != CS16_MODEL_CS16)
        return false;
    if (!IsPlayerAlive(client))
        return false;
    return CS2M_IsSurvivor(client);
}

/* Mode 2 = "CS 1.6 shape" (docs\77): the pop itself is the same lift mode 0 ships
 * (engine un-crouch ~17.2 u + impulse for the difference) -- docs\62 §1.5's external
 * definition of a CS 1.6 pop is a +18 u DISPLACEMENT, not an arc.  What mode 2 adds
 * is the chain half: the landing tick of a mode-2 pop is friction-free (P-D), so a
 * run of pops can keep its speed the way a CS 1.6 CJ/MCJ run does.  Mode 0 stays the
 * untouched acceptance baseline (no P-D); mode 1 stays the taller/longer variant. */
stock bool CS16_PopMode2()
{
    return (g_cvCS16DuckPopMode != null && GetConVarInt(g_cvCS16DuckPopMode) == 2);
}

/* docs\78: a landing assist (hold / auto) implies the pop itself.  One helper so
 * the release request (TrackDuckIntent), the delivery gate and the landing row
 * can never disagree about whether "the pop" is on.  Before this, only the
 * delivery gate knew about the implication: with duck_pop 0 and duck_pop_hold 1
 * TrackDuckIntent never raised POP-REQ and the pop mode 0/2 lift could never be
 * armed at all. */
stock bool CS16_DuckPopOn()
{
    return (g_cvCS16DuckPop != null && GetConVarBool(g_cvCS16DuckPop))
        || (g_cvCS16DuckPopHold != null && GetConVarBool(g_cvCS16DuckPopHold))
        || (g_cvCS16DuckPopAuto != null && GetConVarBool(g_cvCS16DuckPopAuto));
}

/* P3 replaces this with the cs1.6 weapon table; until then the cached engine
 * cap is the base.  Cached once per weapon, never re-read after a write. */
/* Raw target before the shared speed layers: the cs1.6 table wins when it knows
 * the weapon (keys are L4D2 classnames, so the table is filled from the gun the
 * player holds); unknown weapons fall back to the engine's m_flMaxspeed, then to
 * 250.  `derived` reports WHICH of those happened, because the two sources need
 * different treatment by the caller (see CS16_BaseSpeed). */
float CS16_BaseSpeedRaw(int client, bool &derived)
{
    derived = false;

    if (g_cvCS16Weapons != null && GetConVarBool(g_cvCS16Weapons) && g_hCS16Weapons != null)
    {
        char cls[64];
        GetClientWeapon(client, cls, sizeof(cls));

        float table = 0.0;
        if (g_hCS16Weapons.GetValue(cls, table) && table > 1.0)
        {
            derived = true;
            return table;
        }
    }

    if (g_fCS16Base[client] > 1.0)
        return g_fCS16Base[client];

    float cur = GetEntPropFloat(client, Prop_Data, "m_flMaxspeed");
    if (cur > 1.0)
    {
        g_fCS16Base[client] = cur;
        return cur;
    }
    return 250.0;
}

/* The cs1.6 model's per-tick speed target.
 *
 * 1.0.45: the SHARED speed layers apply here too.  `cs2movement_injury_*` and
 * `cs2movement_water_*` are advertised as layers that keep working under either
 * model (docs\56 section 5.1), and for the cs2 model they do -- through
 * CS2M_MoveEngineTarget().  The cs1.6 model never calls that function: it derives
 * its own target, so an injured survivor walked at the full weapon speed while
 * the status page still reported the injury layer as live.  That is exactly the
 * "knob says on, nothing happens" trap docs\47 section 5 names, and it hits KZ
 * players hardest, because a limp is the one thing that changes how a jump
 * route has to be taken.
 *
 * Applied ONLY when the speed came from the table (`derived`).  The fallback
 * path adopts the engine's m_flMaxspeed, and the engine-speed layer has already
 * written the injured/water-adjusted value there -- multiplying again would
 * square the ratio (0.6 -> 0.36).
 *
 * Cost: two prop reads per client per tick.  The cs2 path does the same work in
 * its own target function, so this is not new overhead class. */
float CS16_BaseSpeed(int client)
{
    bool derived = false;
    float speed = CS16_BaseSpeedRaw(client, derived);
    if (!derived)
        return speed;

    speed = CS2M_InjuryApply(client, speed);
    speed = CS2M_WaterApply(client, speed);
    return speed;
}

/* The engine has ALREADY applied its own friction (sv_friction 5.19 under the
 * cs2 preset) before PostThink runs.  Rather than compensate for it, PostThink
 * now REBUILDS the horizontal move from the velocity this module wrote last
 * tick, so the engine's friction and its acceleration never enter the result.
 * That is what lets the acceleration budget see the pre-move speed (prestrafe). */
void CS16_Friction(float vel[3], float dt, float mult = 1.0)
{
    float speed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
    if (speed < 0.1)
        return;

    float stop = GetConVarFloat(g_cvCS16StopSpeed);
    float control = (speed < stop) ? stop : speed;
    float drop = control * GetConVarFloat(g_cvCS16Friction) * mult * dt;
    float newspeed = speed - drop;
    if (newspeed < 0.0)
        newspeed = 0.0;

    newspeed /= speed;
    vel[0] *= newspeed;
    vel[1] *= newspeed;
}

void CS16_Accelerate(float vel[3], const float wish[3], float wishspeed, float dt)
{
    if (wishspeed <= 0.0)
        return;

    float current = vel[0] * wish[0] + vel[1] * wish[1];
    float addspeed = wishspeed - current;
    if (addspeed <= 0.0)
        return;

    float accelspeed = GetConVarFloat(g_cvCS16Accel) * dt * wishspeed;
    if (accelspeed > addspeed)
        accelspeed = addspeed;

    vel[0] += accelspeed * wish[0];
    vel[1] += accelspeed * wish[1];
}

void CS16_AirAccelerate(float vel[3], const float wish[3], float wishspeed, float dt)
{
    if (wishspeed <= 0.0)
        return;

    /* P3: the 30 u/s cap is GoldSrc hard-coded (no cvar there).  It is a cvar
     * here only so a measurement can prove the cap is what bites. */
    float capped = wishspeed;
    float aircap = GetConVarFloat(g_cvCS16AirCap);
    if (aircap > 0.0 && capped > aircap)
        capped = aircap;

    float current = vel[0] * wish[0] + vel[1] * wish[1];
    float addspeed = capped - current;
    if (addspeed <= 0.0)
        return;

    /* GoldSrc uses the *uncapped* wishspeed for the acceleration budget. */
    float accelspeed = GetConVarFloat(g_cvCS16AirAccel) * dt * wishspeed;
    if (accelspeed > addspeed)
        accelspeed = addspeed;

    vel[0] += accelspeed * wish[0];
    vel[1] += accelspeed * wish[1];
}

/* OnPlayerRunCmd stage: build the wish direction from the VIEW ANGLES and the
 * movement buttons.  The `vel` array this callback receives is the player's
 * current velocity, not a wish vector -- using it made wishdir equal to the
 * velocity direction, so turning could never lag the wish and prestrafe was
 * mathematically impossible (measured: K1 pinned at exactly the weapon speed
 * for every turn rate). */
Action CS16_OnRunCmd(int client, int &buttons, float vel[3], float angles[3])
{
    #pragma unused vel

    /* One-tick jump arming (docs\31 C-2).  Cleared on every command and set
     * again below only when the engine is being asked to jump while on the
     * ground, so the impulse detour can prove "this is a jump" from the input
     * instead of from the value it is about to overwrite. */
    g_bCS16JumpArmed[client] = false;

    /* docs\73 stage 4: if the previous command armed the pop window on the jump-height
     * constant, this is the command that puts the steady height back.  Before every other
     * block on purpose -- an ordinary jump must never run on the pop's height. */
    CS16_JumpHeightRestoreTick();



    float yaw = DegToRad(angles[1]);
    float fx = Cosine(yaw);
    float fy = Sine(yaw);

    /* Source right vector for a yaw: (sin, -cos). */
    float rx = fy;
    float ry = -fx;

    float fwd = 0.0;
    float side = 0.0;
    if ((buttons & IN_FORWARD) != 0)   fwd += 1.0;
    if ((buttons & IN_BACK) != 0)      fwd -= 1.0;
    if ((buttons & IN_MOVERIGHT) != 0) side += 1.0;
    if ((buttons & IN_MOVELEFT) != 0)  side -= 1.0;

    float wx = fx * fwd + rx * side;
    float wy = fy * fwd + ry * side;
    float len = SquareRoot(wx * wx + wy * wy);

    if (len > 0.001)
    {
        g_fCS16Wish[client][0] = wx / len;
        g_fCS16Wish[client][1] = wy / len;
        g_fCS16Wish[client][2] = 0.0;
        g_bCS16Moving[client] = true;
    }
    else
    {
        g_fCS16Wish[client][0] = 0.0;
        g_fCS16Wish[client][1] = 0.0;
        g_fCS16Wish[client][2] = 0.0;
        g_bCS16Moving[client] = false;
    }

    g_iCS16Buttons[client] = buttons;
    g_fCS16ViewYaw[client] = angles[1];

    /* P-C (docs\66 §5.3): the in-air second duck.  Deliberately BEFORE
     * TrackDuckIntent so the release edge is classified like any other press,
     * and guarded by !FL_ONGROUND so it can never be mistaken for a ground tap
     * (a ground press would be a second pop, not a second duck).
     *
     * docs\73 §8.12: the cvar has to be tested HERE, not only where the delay is
     * chosen (:708).  Measured on a listen host 2026-12-13 01:07: with
     * `cs16movement_duck_pop_air 0` three pops still produced three
     * POP-AIR-PRESS lines, because this condition only looked at the pop's air
     * flag and the cvar merely picked delay 2 vs 0.  A knob whose "0 = off" text
     * does not stop the behaviour is the docs\47 §5 trap. */
    bool popAirOn = (g_cvCS16DuckPopAir != null) && GetConVarBool(g_cvCS16DuckPopAir);
    if (popAirOn && g_bCS16PopAir[client] && (GetEntityFlags(client) & FL_ONGROUND) == 0)
    {
        if (g_iCS16PopAirDelay[client] > 0)
        {
            g_iCS16PopAirDelay[client]--;
        }
        else if (g_iCS16PopAirHold[client] > 0)
        {
            g_iCS16PopAirHold[client]--;
            buttons |= IN_DUCK;
            if (g_iCS16PopAirHold[client] == 0)
            {
                g_iCS16PopAirRels++;
            }
        }
        else if (!g_bCS16PopAirDucked[client])
        {
            /* Exactly once per air phase.  The first version used "nothing is
             * held" as the trigger and re-pressed every air phase tick after the
             * hold expired (measured 2026-12-12: POP-AIR-PRESS x3 inside one
             * 0.25 s flight).  A per-phase flag cannot do that. */
            int hold = (g_cvCS16DuckPopAirTicks != null) ? GetConVarInt(g_cvCS16DuckPopAirTicks) : 4;
            if (hold < 1)
                hold = 1;
            g_bCS16PopAirDucked[client] = true;
            g_iCS16PopAirHold[client] = hold;
            g_iCS16PopAirFires++;
            buttons |= IN_DUCK;
        }
    }

    /* Duck intent, taken from the button for the same reason jump intent is: the
     * engine's FL_DUCKING / m_bDucked say what the hull is doing, not what the
     * player asked for, and L4D2 flags a jump as ducking on its first tick. */
    CS16_TrackDuckIntent(client, buttons);

    /* P-B (docs\66 §5.1): deliver a standing half-duck release as an injected
     * jump button.  Ordering matters and is the whole design:
     *   - after CS16_TrackDuckIntent, because that is what raised the request;
     *   - before the button bookkeeping below, because that is what decides
     *     whether the takeoff gets booked as a jump.
     * The bit is guarded by the ground test for the same reason a real press is:
     * a pop off the ground is a jump in the engine's eyes and nothing else. */
    /* AUTO-POP (docs\66 §5.7): the answer to a landing.  Same shape as the
     * crouch-edge path below -- it just skips the edge, because the edge is what
     * costs the ground time. */
    if (g_bCS16AutoPopRequest[client])
    {
        /* Who raised it decides what the gate is (docs\71): pop_auto is
         * unconditional, pop_hold requires the SAME key still being held, so a
         * player who lets go during the flight keeps the ground time (and the
         * friction) that releasing implies. */
        int popSrc = g_iCS16AutoPopSrc[client];
        bool popHold = (popSrc == 2);
        g_bCS16AutoPopRequest[client] = false;
        g_iCS16AutoPopSrc[client] = 0;
        /* Armed = the switch that raised it is still on.  Ranked before the rest
         * because `||` would otherwise swallow every following condition. */
        /* Armed = a switch is still on; the KEY is checked separately below, so a
         * release between the landing and this command cancels the pop. */
        bool armed = (g_cvCS16DuckPopAuto != null && GetConVarBool(g_cvCS16DuckPopAuto))
                  || (g_cvCS16DuckPopHold != null && GetConVarBool(g_cvCS16DuckPopHold));
        /* docs\78 fix: a landing assist (hold / auto) implies the pop itself.
         * Before this, the base switch `cs16movement_duck_pop` was a separate gate
         * that defaults to 0, so turning on "按住蹲键自动小跳" alone did nothing and
         * said nothing -- the row was on, the landing was silent, and the only way
         * to find out was to read the cvar list. */
        bool basePopOn = CS16_DuckPopOn();
        /* docs\71/72: both scopes need the player's own key at the landing AND still
         * at this delivery command (releasing cancels the pending assist).  The lift
         * driver below then overrides that key only for the synthetic short press. */
        if (armed
            && (buttons & IN_DUCK) != 0
            && basePopOn
            && (GetEntityFlags(client) & FL_ONGROUND) != 0
            && IsPlayerAlive(client)
            && !IsFakeClient(client)          /* a bot does not need the assist, and
                                               * without this every cs1.6 bot on the bed
                                               * bounces forever (measured 15:51) */
            && g_eCS16Model[client] == CS16_MODEL_CS16)
        {
            /* 2026-12-14 final: every mode is now delivered on the landing command
             * as a direct IN_JUMP, exactly like mode 1.  The synthetic duck cycle
             * tried for modes 0/2 could not fire at ground contact: a fully ducked
             * engine needs ~15 ticks to clear m_bDucked, so the pop left ~22 ticks
             * (0.34 s) after touching the floor -- "the character is already walking
             * on the floor".  A direct jump while duck is held takes off on the next
             * command (mode 1: landing tk 9451 -> POP-AUTO tk 9452, apex 35.19).
             * Height compensation for the held-duck jump is in CS16_PopConstArm and
             * the jump detour, selected by g_bCS16PopDirect. */
            int popModeNow = (g_cvCS16DuckPopMode != null) ? GetConVarInt(g_cvCS16DuckPopMode) : 0;
            g_bCS16PopDirect[client] = (popModeNow != 1);
            buttons |= IN_JUMP;
            g_bCS16PopJump[client] = true;
            /* docs\73 stage 4: on a host with no jump detour the tier is delivered by
             * arming the jump-height constant for this one command. */
            CS16_PopConstArm(client);
            g_bCS16PopAir[client] = true;
            float autoOrg[3];
            GetClientAbsOrigin(client, autoOrg);
            g_fCS16PopTakeZ[client] = autoOrg[2];
            g_fCS16PopApex[client] = 0.0;
            g_iCS16AutoPopFires[client]++;
            g_iCS16PopFires++;
        }
        else if (popHold && armed)
        {
            /* The player released the key between the landing and this command.
             * That is the cancel path, and it is logged because "I held duck and
             * nothing happened" must be answerable from the trace. */
        }
    }

    /* JUMP BUFFER (docs\66 §5.9): remember an in-air jump PRESS, then deliver it
     * on the first grounded command inside the window.  Edge-triggered on
     * purpose: holding the key must not re-arm every tick, or every landing
     * becomes an automatic hop and the technique disappears. */
    g_bCS16BufferJump[client] = false;
    if (g_cvCS16JumpBuffer != null && IsPlayerAlive(client)
        && g_eCS16Model[client] == CS16_MODEL_CS16)
    {
        int bufTicks = GetConVarInt(g_cvCS16JumpBuffer);
        bool grounded = (GetEntityFlags(client) & FL_ONGROUND) != 0;

        if (bufTicks > 0 && !grounded && (buttons & IN_JUMP) != 0
            && (g_iCS16PrevButtons[client] & IN_JUMP) == 0)
        {
            g_iCS16JumpBufTick[client] = GetGameTickCount();
        }

        if (bufTicks > 0 && grounded && g_iCS16JumpBufTick[client] > 0
            && (GetGameTickCount() - g_iCS16JumpBufTick[client]) <= bufTicks)
        {
            buttons |= IN_JUMP;
            g_bCS16BufferJump[client] = true;
            g_iCS16BufferFires++;
            g_iCS16JumpBufTick[client] = 0;
        }
        g_iCS16PrevButtons[client] = buttons;
    }

    /* HOLD-JUMP AUTO BHOP delivery (docs\71 §A / §5.3).  Two commands, not one:
     *   edge==2  clear IN_JUMP   (the release half; friction skipped, ground only)
     *   edge==1  set   IN_JUMP   (the press half -- THIS is the edge the engine acts on)
     * Placed AFTER the jump-buffer block on purpose: that block clears
     * g_bCS16BufferJump at its top, and the friction skip we need lives in exactly
     * that flag.  Placed after the pop blocks too, so a pop that already pressed this
     * command wins (g_bCS16PopJump). */
    if (g_iCS16BhopEdge[client] > 0)
    {
        /* Armed = a switch is still on.  The KEY is what stops it, checked below, so a
         * release between the landing and the press half cancels the hop instead of
         * adding one more (that was the 全服 trampoline, one tick later). */
        bool bhopArmed = (g_cvCS16BhopAuto != null && GetConVarBool(g_cvCS16BhopAuto))
                      || (g_cvCS16BhopHold != null && GetConVarBool(g_cvCS16BhopHold));
        /* Ask the player again: a release before the press half cancels it, in BOTH
         * scopes (owner: "不应该是判定玩家什么时候松开跳跃键吗").  Read the PRE-EDIT
         * buttons -- the release half cleared them on the previous command, so
         * `buttons` here says nothing about what the hand is doing. */
        bool stillHeld = (g_iCS16Buttons[client] & IN_JUMP) != 0;

        if (!bhopArmed || (!stillHeld && g_iCS16BhopEdge[client] == 1))
        {
            g_iCS16BhopEdge[client] = 0;
            g_iCS16BhopSrc[client] = 0;
        }
        else if (g_iCS16BhopEdge[client] == 2)
        {
            buttons &= ~IN_JUMP;
            g_bCS16BufferJump[client] = true;      /* the pair's ground ticks are free */
            g_iCS16BhopEdge[client] = 1;
            g_iCS16PrevButtons[client] = buttons;
        }
        else
        {
            buttons |= IN_JUMP;
            g_bCS16BufferJump[client] = true;
            g_iCS16BhopEdge[client] = 0;
            g_iCS16BhopSrc[client] = 0;
            g_iCS16BhopFires++;
            g_iCS16BhopHoldFires[client]++;
            /* Keep the edge bookkeeping honest: without this the buffer block would
             * see a held key as a fresh press next command and arm itself again. */
            g_iCS16PrevButtons[client] = buttons;
        }
    }

    if (g_bCS16PopRequest[client])
    {
        g_bCS16PopRequest[client] = false;
        if (CS16_DuckPopOn()
            && (GetEntityFlags(client) & FL_ONGROUND) != 0
            && IsPlayerAlive(client))
        {
            buttons |= IN_JUMP;
            g_bCS16PopJump[client] = true;
            g_bCS16PopDirect[client] = false;
            /* docs\73 stage 4: same one-command constant window as the auto-pop above. */
            CS16_PopConstArm(client);
            /* Also mark the AIR PHASE here, not in the detour: the engine fires
             * player_jump around the same time it calls the jump function, and
             * the order of those two is not documented anywhere.  One flag set
             * before either of them runs cannot depend on that order. */
            g_bCS16PopAir[client] = true;
            /* P-C: schedule the in-air second duck.  Two ticks, because the tick
             * that carries the pop is still a ground tick in the engine's eyes
             * (the takeoff happens inside it), so pressing on the next command
             * would be a ground press and would open a second pop instead. */
            g_iCS16PopAirDelay[client] = (g_cvCS16DuckPopAir != null && GetConVarBool(g_cvCS16DuckPopAir)) ? 2 : 0;
            g_iCS16PopAirHold[client] = 0;
            g_bCS16PopAirDucked[client] = false;
            float takeOrg[3];
            GetClientAbsOrigin(client, takeOrg);
            g_fCS16PopTakeZ[client] = takeOrg[2];
            g_fCS16PopApex[client] = 0.0;
            g_iCS16PopFires++;
        }
    }

    /* Jump intent is taken from the button state, not from the player_jump
     * event: the event arrives after the engine has already applied its own
     * impulse (and sometimes after our takeoff edge), which left the pending
     * flag unset and the flight on the engine's 301.993 trajectory. */
    /* Option A: write the impulse BEFORE the engine moves, the same place
     * cs2movement writes its own jump impulse.  PostThink proved too late (the
     * engine recomputes vertical velocity during movement). */
    if ((buttons & IN_JUMP) != 0 && (GetEntityFlags(client) & FL_ONGROUND) != 0)
    {
        /* P-B (docs\66): a pop needs the ARMED flag (the detour only answers an
         * armed takeoff) but must NOT open a jump record -- "not a jump" is the
         * property the whole technique rests on, and here it is enforced where
         * the record is made rather than argued about afterwards. */
        g_bCS16JumpArmed[client] = true;
        if (!g_bCS16PopJump[client])
            g_bCS16JumpPending[client] = true;

#if CS16_JUMP_VIA_RUNCMD
        float jv[3];
        GetEntPropVector(client, Prop_Data, "m_vecVelocity", jv);
        jv[2] = GetConVarFloat(g_cvCS16JumpSpeed);
        SetEntPropVector(client, Prop_Data, "m_vecVelocity", jv);
#endif
    }

    return Plugin_Continue;
}


/* 1.0.84 (player-release): one delivery for both cs2-model pop paths: the manual
 * half-duck release edge and the landing-triggered auto-pop (duck_pop_hold /
 * duck_pop_auto, every mode 0/1/2 with the same direct-jump semantics as the
 * cs1.6 path in CS16_OnRunCmd).  direct=true marks the held-duck landing jump
 * (g_bCS16PopDirect) so the listen-host height channel and the detour use the
 * direct-lift height; direct=false is the release-edge pop. */
bool CS16_PopDeliverCs2(int client, int &buttons, bool direct)
{
    if (!CS16_DuckPopOn())
        return false;
    if ((GetEntityFlags(client) & FL_ONGROUND) == 0)
        return false;
    if (!IsPlayerAlive(client))
        return false;

    int popModeNow = (g_cvCS16DuckPopMode != null) ? GetConVarInt(g_cvCS16DuckPopMode) : 0;
    buttons |= IN_JUMP;
    /* The jump detour reads these two flags: JumpArmed proves this is a takeoff,
     * PopJump selects the pop impulse instead of a normal jump. */
    g_bCS16JumpArmed[client] = true;
    g_bCS16PopJump[client] = true;
    g_bCS16PopDirect[client] = direct ? (popModeNow != 1) : false;
    CS16_PopConstArm(client);
    g_bCS16PopAir[client] = true;
    g_iCS16PopAirDelay[client] = (g_cvCS16DuckPopAir != null && GetConVarBool(g_cvCS16DuckPopAir)) ? 2 : 0;
    g_iCS16PopAirHold[client] = 0;
    g_bCS16PopAirDucked[client] = false;
    float takeOrg[3];
    GetClientAbsOrigin(client, takeOrg);
    g_fCS16PopTakeZ[client] = takeOrg[2];
    g_fCS16PopApex[client] = 0.0;
    if (direct)
        g_iCS16AutoPopFires[client]++;
    g_iCS16PopFires++;
    return true;
}

/* 1.0.77/1.0.84 (player-release): duck pop on the cs2 movement path.  The cs1.6
 * path raises its requests in CS16_TrackDuckIntent / OnPostThink and answers them
 * in CS16_OnRunCmd; the cs2 path never reaches those.  This mirrors BOTH:
 *   - on landing (air -> ground) with duck held on the landing command and
 *     hold/auto armed, raise g_bCS2AutoPopRequest and deliver on this command
 *     (the direct held-duck jump, modes 0/1/2);
 *   - on a manual half-duck release (ground, press shorter than duck_full_ms),
 *     raise g_bCS2PopRequest and deliver in the same command.
 * The two-switch condition is CS16_DuckPopOn(), so an assist switch implies the
 * pop itself just like the cs1.6 path.  Returns true when buttons changed. */
bool CS16_PopAssistCs2(int client, int &buttons)
{
    if (client < 1 || client > MaxClients)
        return false;

    /* Restore the steady jump height from the previous command's one-tick window
     * (the same call CS16_OnRunCmd makes at its top). */
    CS16_JumpHeightRestoreTick();

    if (!IsClientInGame(client) || !IsPlayerAlive(client))
        return false;

    bool nowGround = (GetEntityFlags(client) & FL_ONGROUND) != 0;
    int preButtons = buttons;
    bool changed = false;

    /* Landing tick L -> this call is L+1, the same transition the bhop helper
     * uses: lastGround is false (L started airborne), nowGround is true. */
    if (g_bCS2PopGroundValid[client] && !g_bCS2PopLastGround[client] && nowGround)
    {
        bool popAutoSw = (g_cvCS16DuckPopAuto != null && GetConVarBool(g_cvCS16DuckPopAuto));
        bool popHoldSw = (g_cvCS16DuckPopHold != null && GetConVarBool(g_cvCS16DuckPopHold));
        if ((popAutoSw || popHoldSw)
            && (g_iCS2PopLastButtons[client] & IN_DUCK) != 0
            && (g_iCS2PopLastButtons[client] & IN_JUMP) == 0
            && !IsFakeClient(client))
            g_bCS2AutoPopRequest[client] = true;
    }

    /* AUTO-POP delivery first (same order as CS16_OnRunCmd): the switch must
     * still be armed and the player's own duck key must still be down. */
    if (g_bCS2AutoPopRequest[client])
    {
        g_bCS2AutoPopRequest[client] = false;
        if ((buttons & IN_DUCK) != 0 && !IsFakeClient(client))
            changed = CS16_PopDeliverCs2(client, buttons, true);
    }

    bool held = (buttons & IN_DUCK) != 0;
    bool wasHeld = g_bCS2DuckHeld[client];
    if (held && !wasHeld)
    {
        g_iCS2DuckStartTick[client] = GetGameTickCount();
    }
    else if (!held && wasHeld)
    {
        int fullMs = (g_cvCS16DuckFullMs != null) ? GetConVarInt(g_cvCS16DuckFullMs) : 400;
        int heldTicks = GetGameTickCount() - g_iCS2DuckStartTick[client];
        if (heldTicks < 0)
            heldTicks = 0;
        int heldMs = RoundToNearest(float(heldTicks) * GetTickInterval() * 1000.0);
        if (nowGround && heldMs < fullMs && CS16_DuckPopOn())
            g_bCS2PopRequest[client] = true;
    }
    g_bCS2DuckHeld[client] = held;

    if (!changed && g_bCS2PopRequest[client])
    {
        g_bCS2PopRequest[client] = false;
        if (CS16_DuckPopOn() && nowGround && IsPlayerAlive(client))
        {
            if (CS16_PopDeliverCs2(client, buttons, false))
                changed = true;
        }
    }
    else if (changed)
        g_bCS2PopRequest[client] = false;

    g_bCS2PopLastGround[client] = nowGround;
    g_bCS2PopGroundValid[client] = true;
    g_iCS2PopLastButtons[client] = preButtons;
    return changed;
}

public bool CS16_TraceFilterSelf(int entity, int contentsMask, any data)
{
    return entity != data;
}

/* P6 edge friction.  Probe one body width ahead at foot height and look
 * straight down: a player about to leave a ledge has no ground under that
 * point, which is the cheapest server-side stand-in for the engine's own edge
 * test.
 *
 * This is an APPROXIMATION.  docs/13 P6 carries the multiplier (2) from one
 * source only, and nothing in the published material says how far the probe
 * should reach, so the 12 u / 24 u box is a documented choice, not a measured
 * value.  It is conservative on purpose: a trace that starts inside solid
 * (wall, prop) counts as "no edge", so the approximation can only brake less
 * than CS 1.6, never more.  K8 is what turns this into a verified behaviour. */
/* Track the player's own duck edge and decide, on release, whether this was a
 * HALF duck.  CS 1.6's short float comes from exactly that case: releasing while
 * the duck is still in progress makes the engine raise the hull (up to 18 u), and
 * a player who jumps in the same breath gets that lift on top of the impulse.
 * "In progress" is read from the engine's own state machine
 * (m_nDuckTimeMsecs / m_bDucked), not inferred from tick counts, so a slow or
 * fast duck rate cannot change the verdict. */
void CS16_TrackDuckIntent(int client, int buttons)
{
    bool held = (buttons & IN_DUCK) != 0;
    bool wasHeld = g_bCS16DuckHeld[client];

    if (held && !wasHeld)
    {
        g_iCS16DuckStartTick[client] = GetGameTickCount();
    }
    else if (!held && wasHeld)
    {
        /* The release edge is classified by the engine's own duck state, and by
         * whether the player is on the ground.  Those two axes matter separately:
         *   ground + half duck  -> the count jump (pay at the NEXT takeoff, and the
         *                          window below keeps it to this jump);
         *   air    + half duck  -> cannot lift (measured: no vertical write outside
         *                          the jump detour survives), so it is BANKED and
         *                          spent at the next takeoff.  Several banks stack,
         *                          which is the climbing half of MCJ. */
        bool onground = (GetEntityFlags(client) & FL_ONGROUND) != 0;

        /* How long THIS press lasted is the only signal that means the same thing on
         * both paths.  The engine counter was tried first and it is not portable:
         *   ground, 55 ms tap -> m_nDuckTimeMsecs 955 (counts DOWN from ~1000)
         *   airborne, 55 ms tap -> m_nDuckTimeMsecs 0, m_bDucked 1 (no transition runs)
         * so an airborne tap read as "finished" and never banked a count.  Our own
         * press-edge tick stamp works everywhere; the engine values stay in the log as
         * a cross-check rather than as the verdict. */
        int duckMs = 0;
        int ducked = 0;
        CS2M_CrouchGetIntProp(client, "m_nDuckTimeMsecs", duckMs);
        CS2M_CrouchGetIntProp(client, "m_bDucked", ducked);

        int fullMs = (g_cvCS16DuckFullMs != null) ? GetConVarInt(g_cvCS16DuckFullMs) : 400;
        int heldTicks = GetGameTickCount() - g_iCS16DuckStartTick[client];
        if (heldTicks < 0)
            heldTicks = 0;
        int heldMs = RoundToNearest(float(heldTicks) * GetTickInterval() * 1000.0);
        bool fullyDucked = (heldMs >= fullMs);


        if (fullyDucked)
        {
            g_iCS16DuckFullReleases[client]++;
        }
        else
        {
            g_iCS16DuckPartialReleases[client]++;

            if (!onground)
            {
                if (g_cvCS16DuckAir != null && GetConVarBool(g_cvCS16DuckAir)
                    && g_iCS16DuckAirCounts[client] < CS16_DUCK_AIR_MAX)
                {
                    g_iCS16DuckAirCounts[client]++;
                }
            }
            else
            {
                g_iCS16DuckReleaseTick[client] = GetGameTickCount();
                if (g_cvCS16DuckSlide != null && GetConVarBool(g_cvCS16DuckSlide))
                {
                    /* Applied HERE, in OnPlayerRunCmd, not in PostThink -- measured
                     * 2026-12-11 23:36: the same impulse written from PostThink moved
                     * nothing (z constant 172.93 over 400 ms while the log showed
                     * vz=164.9), because the engine recomputes the vertical velocity
                     * during movement.  The jump detour remains the write that lands;
                     * this call is the free-standing attempt kept for measurement. */
                    CS16_ApplyDuckLift(client);
                }

                /* P-B (docs\66 §5.1): the release asks for a pop.  It is only a
                 * REQUEST here -- the press itself is delivered in the same
                 * CS16_OnRunCmd, after this function returns, so the whole thing
                 * happens inside one command and the client sees one tick of
                 * lift instead of an input glitch. */
                if (CS16_DuckPopOn())
                {
                    g_bCS16PopRequest[client] = true;
                }
            }
        }
    }

    g_bCS16DuckHeld[client] = held;
}

/* Apply a pending half-duck lift.  Runs once per integration, before the model
 * writes its velocity, so the lift and the tick's physics see the same origin.
 *
 * The lift is BOUNDED BY A HULL TRACE, the way CS 1.6's PM_TryToUnDuck is: it tries
 * to stand up and only moves as far as there is room.  A release under a low
 * ceiling therefore lifts less (often nothing), instead of teleporting the player
 * into geometry.  `dist - 1.0` leaves a unit of slack so the trace does not count
 * its own end point as a hit on the next tick. */
void CS16_ApplyDuckLift(int client)
{

    float maxLift = (g_cvCS16DuckLift != null) ? GetConVarFloat(g_cvCS16DuckLift) : 0.0;
    if (maxLift <= 0.5)
        return;

    float from[3], to[3];
    GetClientAbsOrigin(client, from);
    to[0] = from[0];
    to[1] = from[1];
    to[2] = from[2] + maxLift;

    float mins[3] = { -16.0, -16.0, 0.0 };
    float maxs[3] = {  16.0,  16.0, 72.0 };
    TR_TraceHullFilter(from, to, mins, maxs, MASK_PLAYERSOLID, CS16_TraceFilterSelf, client);

    /* Start solid means the player is already inside something; lifting would dig
     * them in further, so this release does nothing and says so. */
    if (TR_StartSolid())
    {
        g_fCS16DuckLiftLast[client] = 0.0;
        return;
    }

    float dist = TR_DidHit() ? (maxLift * TR_GetFraction()) : maxLift;
    if (dist < 1.0)
    {
        g_fCS16DuckLiftLast[client] = 0.0;
        return;
    }

    /* Measured 2026-12-11 23:29 on the bed: a positional lift does NOT survive.
     * TeleportEntity moved the survivor 17 u up and L4D2 had the origin back at the
     * old z within the same frame (12 samples over 480 ms, all 172.77) -- client
     * prediction/reconciliation owns the position, so a server-side origin write is
     * undone before it can be observed.  What the ENGINE does own is the vertical
     * velocity (that is why the jump impulse works and why the model only rebuilds
     * the horizontal part), so the lift is delivered as an equivalent one-shot
     * impulse instead: v = sqrt(2*g*h) gives exactly the apex the positional lift
     * would have given, and gravity brings the player back down.
     *
     * `dist` is still the trace-bounded height, so a release under a low ceiling
     * still lifts less.  Never reduces an existing upward speed: a release during
     * a jump's rise must add, not overwrite. */
    float gravity = 800.0;
    ConVar gCv = FindConVar("sv_gravity");
    if (gCv != null)
        gravity = GetConVarFloat(gCv);

    float lift = dist - 1.0;
    float impulse = SquareRoot(2.0 * gravity * lift);

    float curVel[3];
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);
    if (curVel[2] > 0.0)
        impulse += curVel[2];
    curVel[2] = impulse;
    SetEntPropVector(client, Prop_Data, "m_vecVelocity", curVel);

    g_fCS16DuckLiftLast[client] = lift;
    g_iCS16DuckSlides[client]++;
}

float CS16_EdgeMultiplier(int client, const float wish[3])
{
    if (g_cvCS16EdgeFriction == null)
        return 1.0;

    float mult = GetConVarFloat(g_cvCS16EdgeFriction);
    if (mult <= 1.0)
        return 1.0;

    /* Counted before the early returns below: a probe that is never reached and
     * a probe that always starts solid both look like "edge=0" in the stats. */
    g_iCS16EdgeProbes[client]++;

    float len = SquareRoot(wish[0] * wish[0] + wish[1] * wish[1]);
    if (len < 0.001)
    {
        g_iCS16EdgeNoWish[client]++;
        return 1.0;
    }

    float origin[3];
    GetClientAbsOrigin(client, origin);

    float ahead[3];
    ahead[0] = origin[0] + (wish[0] / len) * 12.0;
    ahead[1] = origin[1] + (wish[1] / len) * 12.0;
    /* Start ABOVE the feet on purpose.  The first version started exactly at
     * the entity origin, which sits on the floor surface: the trace then began
     * inside the ground brush, TR_StartSolid() was always true, and the branch
     * never fired (measured 2026-12-04: a 2847 u walk-off still read edge=0). */
    ahead[2] = origin[2] + 8.0;

    float down[3];
    down[0] = ahead[0];
    down[1] = ahead[1];
    down[2] = origin[2] - 24.0;

    TR_TraceRayFilter(ahead, down, MASK_PLAYERSOLID_BRUSHONLY, RayType_EndPoint, CS16_TraceFilterSelf, client);
    if (TR_StartSolid())
    {
        g_iCS16EdgeSolid[client]++;
        return 1.0;
    }
    if (TR_DidHit())
    {
        g_iCS16EdgeHits[client]++;
        return 1.0;
    }
    return mult;
}

public void CS16_OnPostThink(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    if (!CS16_ShouldTakeOver(client))
    {
        /* 1.0.23 stale-velocity guard: whatever this module wrote last tick is
         * only meaningful while it still owns the client.  Death, a model
         * switch or cs16movement_enable 0 all land here, and a surviving cache
         * would be written back onto the next body that uses this slot. */
        CS16_ClearLastVelocity(client);
        return;
    }

    /* docs\39 §4.4 -- integration once per game tick, write-back per usercmd.
     *
     * A repeat call in the SAME tick must not integrate again: it may only put
     * the model's state back where the first call left it (the engine's own
     * friction/acceleration runs between the two calls and moves the property).
     * Counted, because "the branch is unreachable" and "the branch is noise"
     * look identical in the trajectory. */
    int tickNow = GetGameTickCount();
    if (g_iCS16LastPhysTick[client] == tickNow)
    {
        if (g_bCS16WantValid[client])
        {
            /* HORIZONTAL ONLY.  The vertical component is engine-owned (gravity
             * and the jump impulse), so re-asserting the value this call READ
             * would erase the gravity the engine applied between the two calls.
             * Measured 2026-12-10 21:47 with the full vector restored: the client
             * never lands (kz air=528 ticks, apex=798 u, vz read == vz written on
             * every tick) because one gravity step per tick disappears. */
            float hold[3];
            GetEntPropVector(client, Prop_Data, "m_vecVelocity", hold);
            hold[0] = g_fCS16Want[client][0];
            hold[1] = g_fCS16Want[client][1];
            SetEntPropVector(client, Prop_Data, "m_vecVelocity", hold);
            SetEntPropFloat(client, Prop_Data, "m_flMaxspeed", g_fCS16LastMax[client]);
            if (g_cvCS16VelHook != null && GetConVarBool(g_cvCS16VelHook))
                CS2M_MoveSetSpeedLicence(client, g_fCS16LastLicence[client], g_fCS16LastTarget[client]);
        }
        return;
    }

    /* A tick with NO call at all is paid for here (docs\39 §3 Q2): the model
     * integrates over the ticks that actually elapsed, so sum(dt) keeps pace
     * with the wall clock instead of quietly losing a step -- which is what
     * shortened the deduped flight by 11 % and made K4 read 191 u. */
    int gap = 1;
    if (g_iCS16LastPhysTick[client] > 0 && tickNow > g_iCS16LastPhysTick[client])
    {
        gap = tickNow - g_iCS16LastPhysTick[client];
        if (gap > CS16_MAX_TICK_GAP)
            gap = CS16_MAX_TICK_GAP;
    }
    g_iCS16LastPhysTick[client] = tickNow;

    float vel[3];
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);

    int flags = GetEntityFlags(client);
    bool onground = (flags & FL_ONGROUND) != 0;
    bool ducked = (flags & FL_DUCKING) != 0;

    /* Weapon switch: the engine re-sets m_flMaxspeed while standing, so a
     * standing mismatch against our last write means "new weapon", not a
     * conflict.  Adopt it as the new base before multiplying. */
    float engineProp = GetEntPropFloat(client, Prop_Data, "m_flMaxspeed");
    /* A crouch-capped engine value must never become the base (docs\73 §8.7).
     *
     * Measured on the owner's client 2026-12-12 23:41: the crouch target came out 24.9
     * instead of 83.25, i.e. exactly 250 * 0.3 * 0.333 -- the engine had already capped
     * m_flMaxspeed to 0.3x while the cs1.6 model adopted it as the new base, and then
     * multiplied by duckmult again.  The 0.5 tolerance above is for a WEAPON switch
     * (which stays within ~0.5..1.5x); anything below half the current base is the
     * engine's crouch cap arriving one tick before our own `ducked` flag, so it is
     * refused and counted instead of silently halving the model's crouch speed.
     * A real weapon switch at an unusual ratio still gets through on the next tick,
     * because `ducked` is then false AND the prop is no longer capped. */
    /* engineProp <= 1.0 means "the engine did not report a maxspeed this tick", not
     * "the engine capped us": counting that as a refused crouch cap made capref grow
     * ~200/s while standing still (measured 2026-12-13 00:00). */
    bool crouchCapped = (engineProp > 1.0) && (g_fCS16Base[client] > 1.0) &&
                        (engineProp < g_fCS16Base[client] * 0.5);
    if (!ducked && engineProp > 1.0 && !crouchCapped &&
        (g_fCS16LastMax[client] <= 0.0 || FloatAbs(engineProp - g_fCS16LastMax[client]) > 0.5))
    {
        g_fCS16Base[client] = engineProp;
    }
    else if (crouchCapped)
    {
        g_iCS16BaseCapRefused++;
    }

    /* dt is the elapsed game time, not one assumed tick (docs\39 §4.4): `gap` is
     * how many ticks went by since the integration last ran, so a step that was
     * skipped is integrated over, not discarded. */
    float dt = GetTickInterval() * float(gap);
    if (dt <= 0.0)
        dt = 1.0 / 64.0;

    /* Consume the jump intent on the SAME tick the button was seen.  Waiting for
     * the FL_ONGROUND edge cost 2-3 ticks of the engine's own impulse (trace:
     * first airborne sample already 237.29 instead of 268.328), which is why the
     * GoldSrc impulse never reached the trajectory. */
    if (g_bCS16JumpPending[client])
    {
        g_bCS16JumpPending[client] = false;

        g_iCS16JumpAirTicks[client] = 0;
        g_fCS16JumpStartZ[client] = g_fCS16JumpFrom[client][2];
        g_fCS16JumpTakeZ[client] = g_fCS16JumpFrom[client][2];
        g_fCS16JumpApex[client] = 0.0;
        g_fCS16JumpAirPeak[client] = 0.0;
        /* docs\73 section 8.29: the button-tick record open has to reset the air PATH
         * too.  Only the walk-off-ledge site did, so a real jump inherited the previous
         * jump's accumulator (path/len median 1.00 with a 1.49 outlier, and 8 of 36
         * records still below 1.00 -- a path cannot be shorter than its endpoints). */
        g_fCS16JumpAirPath[client] = 0.0;
        GetClientAbsOrigin(client, g_fCS16AirPathFrom[client]);
        g_iCS16ZTrace[client] = 0;

        g_iCS16JumpTakeTick[client] = tickNow;

        int ducks = CS16_ConsumeDuckRun(client);
        g_iCS16JumpDucks[client] = ducks;
        g_iCS16JumpKind[client] = CS16_DuckCountKind(ducks);
        char kindBuf[8];
        CS16_DuckCountName(g_iCS16JumpKind[client], kindBuf, sizeof(kindBuf));

    }

    float wish[3];
    wish[0] = g_fCS16Wish[client][0];
    wish[1] = g_fCS16Wish[client][1];
    wish[2] = 0.0;


    float base = CS16_BaseSpeed(client);
    float duckmult = GetConVarFloat(g_cvCS16DuckMult);
    float target = base * (ducked ? duckmult : 1.0);

    /* Wish speed is a property of the model (weapon / duck), not the length of
     * the input vector; the direction above already carries the input.
     *
     * Air (docs\35 §12): L4D2 flags a survivor as ducking on the JUMP tick, and
     * inheriting that made the whole flight accelerate against the duck target
     * (83.25 instead of 250 -> a 13/tick budget instead of 39).  CS 1.6 never
     * duck-jumps, so an airborne client keeps the standing speed unless the
     * measurement knob is turned off. */
    bool airStanding = (g_cvCS16AirStanding != null) && GetConVarBool(g_cvCS16AirStanding);
    float airTarget = (airStanding) ? base : target;

    /* docs\61 P2: with cs16movement_air_duck 1 the air target follows the PLAYER's
     * duck button instead of the engine's jump-tick flag.  That is the switch the
     * duck-jump family needs: holding duck lowers the air budget, and the release
     * edge is what the half-duck lift above watches.  Default 0 keeps the K1
     * pairing untouched. */
    if (g_cvCS16AirDuck != null && GetConVarBool(g_cvCS16AirDuck))
        airTarget = g_bCS16DuckHeld[client] ? (base * duckmult) : base;
    /* Solvency of the two numbers (P3):
     *   target    -- what the player may reach while running straight; it is
     *                also the acceleration budget, so it stays the weapon speed
     *   engineMax -- the per-player ceiling written to m_flMaxspeed; this is
     *                what lets a strafe overshoot the weapon speed.  It is a
     *                player property, never a global sv_maxspeed, so the
     *                Charger's 500 charge is untouched. */
    float cap = (g_cvCS16EngineCap != null) ? GetConVarFloat(g_cvCS16EngineCap) : 0.0;
    float engineMax = (cap > target) ? cap : target;

    /* Rebuild the horizontal move from what we wrote last tick.  The engine's
     * own friction and acceleration (and its 320 ceiling) are discarded; only
     * the vertical component is taken from the engine, because gravity and the
     * jump impulse stay engine-owned. */
    float prevX = g_fCS16LastVel[client][0];
    float prevY = g_fCS16LastVel[client][1];
    if (prevX == 0.0 && prevY == 0.0)
    {
        /* first tick after spawn / teleport: adopt the engine's horizontal */
        prevX = vel[0];
        prevY = vel[1];
    }
    vel[0] = prevX;
    vel[1] = prevY;

    float edge = 1.0;
    if (onground)
    {
        /* P6: friction is multiplied while the player is about to leave a
         * ledge.  Counted so a run can prove the branch was taken. */
        edge = CS16_EdgeMultiplier(client, wish);
        if (edge > 1.0)
            g_iCS16EdgeTicks[client]++;

        /* P-D (docs\62 §1.2 / docs\66 §5.6): a velocity-mode pop is "not a jump",
         * and the whole point of that is the landing penalty not firing.  The
         * model was still running its own friction on the landing tick, which ate
         * 10-13 u/s per pop -- more than an air strafe can win back in the same
         * hop (measured: airpk 254.88, land 241.8).  So that ONE tick skips
         * friction.  Acceleration still runs, so the player keeps control.
         *
         * Scoped to mode 1 AND to the tick a pop is landing on: ordinary jumps,
         * ledge falls and walk-offs are untouched. */
        bool popLanding = (g_cvCS16DuckPopMode != null && GetConVarInt(g_cvCS16DuckPopMode) == 1)
                       && g_bCS16PopAir[client] && g_bCS16WasAir[client];
        /* mode 2 (docs\77) is a velocity pop too ("not a jump"), so it owes the
         * same one friction-free landing tick; without it a 0.42 s pop lands with
         * 169.7 u/s and loses the same 10-13 u/s mode 1 used to lose. */
        if (CS16_PopMode2() && g_bCS16PopAir[client] && g_bCS16WasAir[client])
            popLanding = true;
        /* JUMP BUFFER: this ground tick exists only to deliver a jump the player
         * already pressed; friction would charge them for our own courtesy. */
        if (g_bCS16BufferJump[client])
            popLanding = true;
        if (popLanding)
        {
            g_iCS16PopNoFricTicks[client]++;
        }
        else
        {
            CS16_Friction(vel, dt, edge);
        }
        CS16_Accelerate(vel, wish, target, dt);
    }
    else
    {
        CS16_AirAccelerate(vel, wish, g_bCS16Moving[client] ? airTarget : 0.0, dt);
    }

    /* Engine-friction pre-compensation (docs\31 C-1, docs\05 搂12.5).
     *
     * Measured 2026-12-09: with `speed` pinned at 250.00 by this module, the
     * player's POSITION only advances at ~226-240 u/s, and the deficit scales
     * with speed.  The mechanism that fits is "the engine applies one tick of
     * its own friction to the value we wrote, then integrates the position with
     * what is left": 250 - 250*f*dt with f~5.2/64 gives 229.7.
     *
     * Writing v/(1 - f*dt) cancels exactly that, at the cost of carrying a
     * slightly larger internal value.  The coefficient is a MEASUREMENT KNOB,
     * not a user parameter: 0 = off (shipped behaviour), and it is deliberately
     * absent from the managed parameter table (managed_params stays 52) so the
     * only way to reach it is sm_cvar.  Once the right value is known it either
     * becomes a constant or the compensation moves into CS16_Friction. */
    float efr = (g_cvCS16EngineFriction != null) ? GetConVarFloat(g_cvCS16EngineFriction) : 0.0;
    if (efr > 0.0 && dt > 0.0)
    {
        float comp = 1.0 / (1.0 - efr * dt);
        if (comp > 1.0 && comp < 4.0)
        {
            vel[0] *= comp;
            vel[1] *= comp;
        }
    }

    /* P9: this module's own ceiling only; the global sv_maxvelocity is never
     * written (docs/12 搂2.6). */
    float maxvel = GetConVarFloat(g_cvCS16MaxVelocity);
    if (maxvel > 0.0)
    {
        float speed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1] + vel[2] * vel[2]);
        if (speed > maxvel)
        {
            float scale = maxvel / speed;
            vel[0] *= scale;
            vel[1] *= scale;
            vel[2] *= scale;
        }
    }

    /* D-2 observation: if m_flMaxspeed no longer holds what we wrote, another
     * layer (cs2movement's detour) touched it in between.  Count it instead of
     * guessing which writer won. */
    float cur = GetEntPropFloat(client, Prop_Data, "m_flMaxspeed");
    if (g_fCS16LastMax[client] > 0.0 && FloatAbs(cur - g_fCS16LastMax[client]) > 0.5)
        g_iCS16DetourHits++;

    /* docs\39 §4.2 -- hand the result to the per-usercmd writer.  The property
     * write stays: other readers and the engine's network state still have to
     * see the model value, and the pre-hook is the one that decides what the
     * movement STEP gets. */
    g_fCS16Want[client][0] = vel[0];
    g_fCS16Want[client][1] = vel[1];
    g_fCS16Want[client][2] = vel[2];
    g_iCS16WantTick[client] = tickNow;
    g_bCS16WantValid[client] = true;

    SetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);
    SetEntPropFloat(client, Prop_Data, "m_flMaxspeed", engineMax);


    /* Speed licence (docs\31 §8.7g/§8.7h).
     *
     * DELIVERY RULE (docs\81 §10, measured 2026-12-13 21:33): the licence IS the
     * number the engine runs at -- cap 250 delivered 250.0, cap 320 delivered
     * 268.4, and with the licence ignored the engine ran its own weapon speed
     * (240 pistol / 215 rifle) while the model claimed 250 / 230.  So what a
     * cs1.6 player is owed is the MODEL'S RUN TARGET, not the engine headroom:
     * the first argument here is `target`, not `engineMax`.  `engine_cap` keeps
     * meaning "prestrafe headroom" and still goes into the m_flMaxspeed property
     * write above, but it must not be the licence value -- that is what made a
     * 250 model run at 268.
     *
     * The property write above is not
     * enough on its own: the engine re-derives m_flMaxspeed between ticks and
     * CPlayerMove::SetupMove samples it into the move before the movement runs.
     * Stating the licence through the engine-speed layer puts it in that very
     * pre-hook, so CheckParameters takes MIN(licence, sv_maxspeed) and WalkMove
     * clamps wishspeed to the model's ceiling instead of the survivor's 220.
     * 0 withdraws it. */
    /* docs\81 section 12 (prestrafe): the engine clamps the player to the licence,
     * so a strafing gain (model 271.8 measured) was delivered as 250.0.  While the
     * player is STRAFING on the ground -- wish more than ~15 degrees off the
     * velocity direction -- state the engine cap instead, which is what
     * cs16movement_engine_cap has always existed for.  Running straight keeps the
     * run target, so the 250 / 230 delivery verified in section 11 is untouched. */
    float licence = target;
    if (g_cvCS16PrestrafeCap != null && GetConVarBool(g_cvCS16PrestrafeCap)
        && onground && engineMax > target && g_bCS16Moving[client])
    {
        float vlen = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
        float wlen = SquareRoot(wish[0] * wish[0] + wish[1] * wish[1]);
        if (vlen > 1.0 && wlen > 0.001)
        {
            float cosang = (vel[0] * wish[0] + vel[1] * wish[1]) / (vlen * wlen);
            if (cosang < 0.966)          /* cos 15 degrees */
                licence = engineMax;
        }
    }
    /* docs\81 §15 (owner, 2026-12-13 23:4x): the WALK key is a real limit, not a
     * ceiling the model owns.  L4D2 sets the move's cap to its walk speed while
     * IN_SPEED is held (docs\38 §3.3), and the client predicts that; stating our
     * 250 over it made every walk release snap back ("Shift 慢走松键还有回拉").
     * Withdraw the licence for those commands and let the engine keep its own. */
    if ((g_iCS16Buttons[client] & IN_SPEED) != 0)
        licence = 0.0;
    g_fCS16LastLicence[client] = licence;

    if (g_cvCS16VelHook != null && GetConVarBool(g_cvCS16VelHook))
        /* Two ceilings: the standing one (run target, or the prestrafe headroom
         * while strafing), and the DUCKED one from the model's own target -- the
         * engine clamps a crouching player on mv+0x38, where it keeps its own
         * 75 u/s (docs\31 §8.7i). */
        CS2M_MoveSetSpeedLicence(client, licence, target);

    g_fCS16LastVel[client][0] = vel[0];
    g_fCS16LastVel[client][1] = vel[1];
    g_fCS16LastVel[client][2] = vel[2];
    g_fCS16LastMax[client] = engineMax;
    g_bCS16VelValid[client] = true;

    g_iCS16Writes++;

    /* Measurement: horizontal speed is what K1/K9 talk about.
     *
     * CAUTION (docs\31 C-1): this value is what *this module wrote*, so it is the
     * model judging itself.  The engine integrated the position with its own
     * friction/acceleration during the same tick, therefore only a displacement
     * rate is evidence of what the player actually did.  The position channel
     * used to be sampled here; it now lives in OnGameFrame (one sample per
     * frame), because PostThink runs 1.1-2.0 times per frame and every extra
     * call saw the same origin and logged dsp=0. */
    float hspeed = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);


    /* Stash what the frame handler prints (it cannot see these locals). */
    g_fCS16LastEdge[client]  = edge;
    g_iCS16LastGround[client] = onground ? 1 : 0;
    g_iCS16LastDuck[client]   = ducked ? 1 : 0;
    /* K3: capture the exact landing tick (air -> ground) instead of relying on
     * the coarse 16-tick telemetry. */
    if (g_bCS16WasAir[client] && onground)
    {
        g_fCS16LandDrop[client] = hspeed - g_fCS16LastSpeed[client];
        g_iCS16LandCount[client]++;

        /* AUTO-POP (docs\66 §5.7): the landing tick is the one moment a count
         * jump must not spend on the ground, so the request is raised HERE and
         * answered by the next command.
         *
         * HOLD-AUTO-POP (docs\71): two reasons to raise it, and they are not the
         * same promise.  pop_auto = "this server pops everyone" (bench primitive,
         * never in the menu).  pop_hold = "this PLAYER asked, with its own key":
         * the duck bit is read from the command that produced this landing, and
         * the delivery re-reads it one command later, so letting go cancels the
         * pop before it exists.  That is what makes the row a personal assist. */
        /* STOP = RELEASE (owner, 2026-12-12 19:5x: "不应该是判定玩家什么时候松开跳跃键吗").
         *
         * Both scopes are now the same SHAPE and only differ in who they are meant for:
         * the two switches are permission ("this assist exists"), and the player's OWN key
         * is the trigger AND the stop switch -- pressed: the landing is assisted, released:
         * the pending assist is cancelled and nothing re-arms.  An unconditional landing
         * assist (the first version of 全服) was a trampoline: it re-armed on every
         * landing, so the only way to stop was turning the cvar off. */
        bool popAutoSw = (g_cvCS16DuckPopAuto != null && GetConVarBool(g_cvCS16DuckPopAuto));
        bool popHoldSw = (g_cvCS16DuckPopHold != null && GetConVarBool(g_cvCS16DuckPopHold));
        bool autoAll  = (popAutoSw || popHoldSw) && (g_iCS16Buttons[client] & IN_DUCK) != 0;
        bool autoHold = autoAll;
        /* docs\71/72: an explicit JUMP hold outranks the duck pop at the same landing.
         * Before this, holding both keys armed the pop, and the pop then CANCELLED the
         * bhop delivery ("pop wins") -- measured on the owner's listen host 22:05:41:
         * BHOP-ARM then BHOP-CANCEL held=1, i.e. the jump key was down and nothing
         * happened.  One landing, one assist: the key the player is asking with wins. */
        bool jumpHeld = (g_iCS16Buttons[client] & IN_JUMP) != 0;
        if (!jumpHeld && (autoAll || autoHold))
        {
            g_bCS16AutoPopRequest[client] = true;
            /* src still names the AUTHORISING switch (1 = 全服, 2 = 个人), even though
             * both now need the key -- "who turned it on" is a different fact from
             * "who is holding", and the trace should be able to say both. */
            g_iCS16AutoPopSrc[client] = popAutoSw ? 1 : 2;
        }

        /* HOLD-JUMP AUTO BHOP (docs\71 §A): the same landing tick, the same two
         * scopes, a different key.  The pop wins when both keys are down -- it is the
         * one that also opens the count, so raising both would book one flight twice. */
        bool bhopAutoSw = (g_cvCS16BhopAuto != null && GetConVarBool(g_cvCS16BhopAuto));
        bool bhopHoldSw = (g_cvCS16BhopHold != null && GetConVarBool(g_cvCS16BhopHold));
        bool bhopAll  = (bhopAutoSw || bhopHoldSw) && (g_iCS16Buttons[client] & IN_JUMP) != 0;
        bool bhopHold = bhopAll;
        if ((bhopAll || bhopHold) && (!(autoAll || autoHold) || jumpHeld))
        {
            /* 2, not 1: the first command of the pair releases the key so the second
             * one is a real press.  See g_iCS16BhopEdge's comment for the measurement
             * that forced this. */
            g_iCS16BhopEdge[client] = 2;
            g_iCS16BhopSrc[client] = bhopAutoSw ? 1 : 2;
            if (bhopHold)
            {
                /* spd= is the HORIZONTAL speed carried into the landing: the one number
                 * that says whether a chain keeps its ground speed or decays.  POP-LAND
                 * only exists on the pop path, so a bhop chain had no per-segment speed
                 * at all until this line (docs\73 stage 5, the human round). */
            }
        }

        /* P-B (docs\66): a pop is not a jump, so its landing must not publish the
         * PREVIOUS jump's dx / air / take numbers as if this pop had flown them.
         * Without this branch the telemetry reports a jump that never happened --
         * the same fault docs\63 §5 lists ("one takeoff recorded as a jump"). */
        if (g_bCS16PopAir[client])
        {
            g_bCS16PopAir[client] = false;
            g_iCS16PopAirDelay[client] = 0;
            g_iCS16PopAirHold[client] = 0;
            g_bCS16PopAirDucked[client] = false;
            g_iCS16PopLands++;
            g_iCS16ZTrace[client] = 0;
        }
        else
        {
            /* Close the jump record: horizontal distance from the takeoff origin. */
            float now[3];
            GetClientAbsOrigin(client, now);
            float dx = now[0] - g_fCS16JumpFrom[client][0];
            float dy = now[1] - g_fCS16JumpFrom[client][1];
            g_fCS16LastJumpLen[client] = SquareRoot(dx * dx + dy * dy);

            g_iCS16LastJumpAir[client] = g_iCS16JumpAirTicks[client];
            g_fCS16LastJumpTake[client] = g_fCS16JumpTakeSpeed[client];
            g_fCS16LastJumpLand[client] = hspeed;
            g_fCS16LastJumpAirPeak[client] = g_fCS16JumpAirPeak[client];
            /* docs\73 section 8.31: the closing frame.  The record closes on the
             * landing tick, before that frame's OnGameFrame sample runs, so the last
             * frame of horizontal movement was never added -- path came out at exactly
             * 63/64 of the endpoint distance (0.984), one sample short.  Add it from the
             * frame sampler's own last origin and re-point that origin at `now`. */
            if (g_bCS16OriginValid[client])
            {
                float cdx = now[0] - g_fCS16LastOrigin[client][0];
                float cdy = now[1] - g_fCS16LastOrigin[client][1];
                g_fCS16JumpAirPath[client] += SquareRoot(cdx * cdx + cdy * cdy);
            }
            g_fCS16LastOrigin[client][0] = now[0];
            g_fCS16LastOrigin[client][1] = now[1];
            g_fCS16LastOrigin[client][2] = now[2];

            g_fCS16LastJumpAirPath[client] = g_fCS16JumpAirPath[client];
            g_fCS16JumpLandZ[client] = now[2];
            g_fCS16JumpDz[client] = now[2] - g_fCS16JumpTakeZ[client];
            g_iCS16ZTrace[client] = 0;
            g_iCS16JumpLandTick[client] = tickNow;
            g_iCS16JumpCount[client]++;

            /* Bhop series: the landing speed of the last few jumps. */
            int slot = g_iCS16BhopCount[client] % CS16_BHOP_SERIES;
            g_fCS16BhopSeries[client][slot] = hspeed;
            g_iCS16BhopCount[client]++;
        }
    }

    /* Walked off a ledge (no jump intent): open a record so falls are still
     * measured.  A real jump was already opened above, on the button tick. */
    if (g_bCS16PrevGround[client] && !onground && !g_bCS16AirZ[client])
    {
        g_iCS16JumpAirTicks[client] = 0;
        g_fCS16JumpStartZ[client] = g_fCS16JumpFrom[client][2];
        g_fCS16JumpTakeZ[client] = g_fCS16JumpFrom[client][2];
        g_fCS16JumpApex[client] = 0.0;
        g_fCS16JumpAirPeak[client] = 0.0;
        g_fCS16JumpAirPath[client] = 0.0;
        GetClientAbsOrigin(client, g_fCS16AirPathFrom[client]);
        g_iCS16ZTrace[client] = 0;
        g_fCS16JumpVz[client] = vel[2];
        g_iCS16JumpTakeTick[client] = tickNow;
    }

    /* PostThink no longer rebuilds the vertical series: option A puts the
     * impulse in front of the engine instead, so the engine's own integration
     * is the single source of truth for gravity. */
    if (!onground)
    {
        g_iCS16JumpAirTicks[client]++;

        /* K1 air channel: the only place a horizontal speed peak can be
         * attributed to the air term rather than to a ground turn. */
        if (hspeed > g_fCS16JumpAirPeak[client])
            g_fCS16JumpAirPeak[client] = hspeed;

        /* Apex: how high the player actually got above the last ground Z.
         * vz^2/(2*800) = 45 u for a correct 268.328 impulse; anything lower
         * means the impulse arrived late or was clamped. */
        float nowZ[3];
        GetClientAbsOrigin(client, nowZ);
        float rise = nowZ[2] - g_fCS16JumpStartZ[client];
        if (rise > g_fCS16JumpApex[client])
            g_fCS16JumpApex[client] = rise;

        /* P-B (docs\66): the pop's height, measured against its OWN takeoff, so
         * "18 u" is a reading rather than an arithmetic claim. */
        if (g_bCS16PopAir[client])
        {
            float risePop = nowZ[2] - g_fCS16PopTakeZ[client];
            if (risePop > g_fCS16PopApex[client])
                g_fCS16PopApex[client] = risePop;
        }
    }
    else
    {
        /* Last known ground position / speed: the true takeoff reference. */
        GetClientAbsOrigin(client, g_fCS16JumpFrom[client]);
        g_fCS16JumpTakeSpeed[client] = g_fCS16LastSpeed[client];
    }
    g_bCS16PrevGround[client] = onground;

    g_bCS16WasAir[client] = !onground;

    g_fCS16LastSpeed[client] = hspeed;
    g_fCS16LastTarget[client] = target;
    if (hspeed > g_fCS16Peak[client])
        g_fCS16Peak[client] = hspeed;

    g_iCS16Tick[client]++;
}

/* D-3: the jump impulse is written after the event fired, so the value is the
 * GoldSrc 268.328 and not a delta on top of L4D2's own impulse. */
public void CS16_Event_PlayerJump(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(GetEventInt(event, "userid"));
    if (client <= 0 || !CS16_ShouldTakeOver(client))
        return;

    /* P-B (docs\66): the engine calls player_jump for a pop too -- it did call
     * the jump function, that is how the lift is delivered.  But a pop is NOT a
     * jump for our bookkeeping, and this handler is the one that opens the record
     * behind TAKEOFF.  Measured 2026-12-12 14:07: without this branch a pop
     * produced TAKEOFF vz=169.70, i.e. the telemetry reported a jump the
     * technique does not have. */
    if (g_bCS16PopAir[client])
        return;

    float vel[3];
    GetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);

    vel[2] = GetConVarFloat(g_cvCS16JumpSpeed);
    SetEntPropVector(client, Prop_Data, "m_vecVelocity", vel);

    /* The event fires BEFORE the engine applies its own jump impulse, so the
     * value written above is overwritten by the engine within the same tick
     * (measured: before=0.00, and the air phase started at ~250 instead of
     * 268.328).
     *
     * 1.0.23 -- honesty note.  The comment here used to say the impulse was
     * "re-asserted in PostThink".  It is not: PostThink only records TAKEOFF
     * telemetry, because both PostThink and OnPlayerRunCmd writes of
     * m_vecVelocity.z were measured to have NO effect (MEMORY.md, K4: 153 u vs
     * the 167.7 u a 268.328 impulse predicts).  The real trajectory stays the
     * engine's 301.993 until a CGameMovement::CheckJumpButton detour is located
     * (signature not found yet).  So cs16movement_jumpspeed is currently a
     * documented NO-OP, not a knob: the pending flag below exists for the
     * takeoff/KZ telemetry only.  Do not remove the write -- it is the probe
     * that proves the overwrite. */
    g_bCS16JumpPending[client] = true;

}

/* K4 (docs\20 搂11): the engine writes the survivor jump impulse itself.
 *
 * FUN_102D6080 (gamedata CS16_JumpImpulse) computes
 *     m_vecVelocity[2] = sqrt(57.0 * 1600.0) * scale
 * and stores it at [mv+0x48].  Everything this module had tried before --
 * OnPlayerRunCmd (option A, docs\20 搂7) and PostThink -- was overwritten by that
 * store, which is why K4 measured 153 u instead of the 167.7 u a 268.328
 * impulse predicts.  A post detour is the only place a different takeoff
 * impulse can survive, so it is the fourth detour and needs the ADR-4 amendment
 * registered in docs\14 (approved 2026-12-08).
 *
 * Scope: survivors whose model is cs16 and whose module is enabled
 * (CS16_ShouldTakeOver already folds in cs16movement_enable, the model, the
 * state machine and the team).  Everyone else -- cs2 clients, baseline clients,
 * the infected -- keeps the engine's 301.98. */
void CS16_JumpHookSetup()
{
    Handle conf = LoadGameConfigFile("cs16movement");
    if (conf == null)
    {
        LogMessage("jump_impulse: gamedata cs16movement.txt missing; K4 stays on the engine impulse");
        return;
    }

    /* docs\72: the return type is a BUILD fact, not a preference.
     *
     * The dedicated build accepts ReturnType_Void for this post hook; the client's server
     * build has been measured rejecting it ("[DHOOKS] FATAL: Failed to find return address
     * of original function") and that FATAL is a crash on the first jump.  So the install
     * is a LADDER: try the shape this host is known to like first, then the other one, and
     * accept whichever DHookEnableDetour() returns true for.  Nothing is installed if both
     * are refused -- an inert cs16 layer is a bad day, a dead game process is worse. */
    ReturnType tries[2];
    if (IsDedicatedServer())
    {
        tries[0] = ReturnType_Void;   /* validated on the bed (detour_hits climbs) */
        tries[1] = ReturnType_Bool;   /* CheckJumpButton returns bool in Source */
    }
    else
    {
        tries[0] = ReturnType_Bool;
        tries[1] = ReturnType_Void;
    }

    for (int t = 0; t < 2; t++)
    {
        g_hCS16JumpDetour = DHookCreateDetour(Address_Null, CallConv_THISCALL, tries[t], ThisPointer_Address);
        if (g_hCS16JumpDetour == null ||
            !DHookSetFromConf(g_hCS16JumpDetour, conf, SDKConf_Signature, "CS16_JumpImpulse"))
        {
            LogMessage("jump_impulse: signature CS16_JumpImpulse missing from gamedata; K4 stays on the engine impulse");
            CloseHandle(conf);
            g_hCS16JumpDetour = null;
            return;
        }
        if (DHookEnableDetour(g_hCS16JumpDetour, true, CS16_OnJumpImpulsePost))
        {
            LogMessage("jump_impulse: post detour installed (return type %s)", t == 0 ? "primary" : "alternate");
            break;
        }
        LogMessage("jump_impulse: return-type variant %d refused by DHooks on this build", t);
        g_hCS16JumpDetour = null;
    }
    CloseHandle(conf);

    if (g_hCS16JumpDetour == null)
    {
        LogMessage("jump_impulse: no return-type variant was accepted (docs\\72); K4 stays on the engine impulse");
        return;
    }

    g_bCS16JumpHookReady = true;
    LogMessage("jump_impulse: post detour installed on the engine jump write (cs16 survivors only)");

    /* C-3: two cvars, one effect.  cs16movement_jumpspeed is now a deprecated
     * probe (the player_jump write), so a server that tuned it must be told it
     * is not the knob that moves the player instead of silently measuring the
     * other one. */
    if (g_cvCS16JumpSpeed != null)
    {
        float probe = GetConVarFloat(g_cvCS16JumpSpeed);
        float live = GetConVarFloat(g_cvCS16JumpImpulse);
        if (FloatAbs(probe - live) > 0.5)
            LogMessage("jump_impulse: cs16movement_jumpspeed %.3f is DEPRECATED and ignored; the live knob is cs16movement_jump_impulse %.3f",
                       probe, live);
    }
}

/* Post hook: the engine has already stored its impulse, so this is the one
 * moment where a different value is not immediately recomputed.
 *
 * The object layout is the same one the CheckParameters hook already relies on
 * (this+4 player, this+8 CMoveData) and was re-read from the decompile of
 * FUN_102D6080 rather than assumed. */
public MRESReturn CS16_OnJumpImpulsePost(Address pThis)
{
    if (!g_bCS16JumpHookReady || g_cvCS16JumpImpulse == null)
        return MRES_Ignored;

    /* Entry trace, capped: "did the detour fire at all, and with what?" is the
     * first question every time this stops working, and without it the only
     * evidence is a takeoff speed that stayed at 237.  Capped so a function that
     * turns out to run every tick cannot flood the log. */

    float impulse = GetConVarFloat(g_cvCS16JumpImpulse);
    if (impulse <= 0.0)
        return MRES_Ignored;

    int playerAddr = LoadFromAddress(pThis + view_as<Address>(4), NumberType_Int32);
    int mvAddr     = LoadFromAddress(pThis + view_as<Address>(8), NumberType_Int32);
    if (playerAddr == 0 || mvAddr == 0)
        return MRES_Ignored;

    int client = CS2M_MoveClientFromPlayerAddress(view_as<Address>(playerAddr));
    bool cs16Owns = CS16_ShouldTakeOver(client);
    /* 1.0.77 (player-release): the cs2-model duck pop uses the same detour for
     * its impulse, but only when a pop jump was armed; ordinary cs2 jumps must
     * keep the engine's own impulse. */
    if (!cs16Owns && !g_bCS16PopJump[client])
    {
        g_iCS16JumpSkipped++;
        return MRES_Ignored;
    }

    /* Keep the engine's own jump modifier (CBasePlayer+0x2180 -> +0x48, default
     * 1.0).  CS 1.6 has no such modifier, but replacing the impulse must not
     * silently delete a server-side one either. */
    float scale = 1.0;
    int extra = LoadFromAddress(view_as<Address>(playerAddr) + view_as<Address>(0x2180), NumberType_Int32);
    if (extra != 0)
        scale = view_as<float>(LoadFromAddress(view_as<Address>(extra) + view_as<Address>(0x48), NumberType_Int32));

    Address vzAddr = view_as<Address>(mvAddr) + view_as<Address>(0x48);
    float vz = view_as<float>(LoadFromAddress(vzAddr, NumberType_Int32));

    /* Primary gate (docs\31 C-2): the input is the proof.  OnPlayerRunCmd armed
     * this flag on the same command that pressed IN_JUMP on the ground, and it
     * lives exactly one tick, so a ramp, a ladder, a teleporter or any other
     * upward write cannot pass for a takeoff any more.
     *
     * The old value test stays as a second sanity check, because 200 still
     * separates a jump from a water jump (100/80) and from gravity (negative). */
    if (!g_bCS16JumpArmed[client])
    {
        g_iCS16JumpSkipped++;
        return MRES_Ignored;
    }
    g_bCS16JumpArmed[client] = false;

    /* Only a jump leaves this much UPWARD speed in the move data.  The engine
     * computes 301.98 * scale and then keeps working inside the same function,
     * so by the time this post hook runs the value has already lost a few
     * gravity ticks (measured 243.54 on 2026-12-08 -- the first version compared
     * against 301.98 with a 1.5 tolerance and therefore never fired).  A water
     * jump stores 100/80, and every other path through this function is gravity
     * going down (negative).  200 separates them cleanly. */
    if (vz < 200.0)
    {
        g_iCS16JumpSkipped++;
        return MRES_Ignored;
    }

    /* P-B (docs\66 §5.1): a duck pop is delivered through this same detour --
     * it is the only vertical write the engine consumes -- but its impulse is
     * solved from the ASKED HEIGHT alone, not from the jump impulse, and the
     * takeoff was never booked as a jump.  Both halves matter: the height is
     * what makes it a pop, the bookkeeping is what makes it "not a jump".
     *
     * The +g*dt/2 is measured, not derived: a write of 268.328 leaves the
     * takeoff at 262.07, i.e. half a tick of gravity is applied inside this same
     * function (docs\61 K4). Solve for the apex the player actually gets. */
    if (g_bCS16PopJump[client])
    {
        g_bCS16PopJump[client] = false;

        float gAcc = 800.0;
        ConVar gCvPop = FindConVar("sv_gravity");
        if (gCvPop != null)
            gAcc = GetConVarFloat(gCvPop);

        float hPop = (g_cvCS16DuckPopH != null) ? GetConVarFloat(g_cvCS16DuckPopH) : 18.0;
        if (hPop < 0.0)
            hPop = 0.0;

        /* A (docs\66 §5.5, owner's call 2026-12-12): the pop is a VELOCITY now,
         * not a displacement.
         *
         * Why this changed: with the impulse paying only the DIFFERENCE from the
         * engine's un-crouch (17 u), the pop's total lift was right (18 u) but its
         * airtime was 0.25 s -- a teleport followed by a fall.  CS 1.6's pop is a
         * 0.42 s ARC, and that airtime is the whole point: it is the window a KZ
         * player accelerates in.  Measured: with 0.25 s of air, an air strafe
         * pays +3..4 and the turn costs -13 on landing (net loss, docs\66 §5.5).
         *
         * So the impulse now pays for the WHOLE asked height.  The pop becomes
         * ~35 u tall (17 un-crouch + 18 impulse) and lasts ~0.42 s -- taller than
         * CS 1.6's 18 u on purpose: airtime was the property worth keeping. */
        bool velMode = (g_cvCS16DuckPopMode != null && GetConVarInt(g_cvCS16DuckPopMode) == 1);
        /* docs\81 §15 (owner, 2026-12-13 23:3x): CS16_POP_NATIVE (17.2) is a GOLD
         * SOURCE fact -- there the engine's un-crouch lifts the origin ~17 u, so the
         * displacement pop only pays the difference.  L4D2 does NOT lift on un-crouch
         * (measured by eye: the view ends up LOWER than standing, and the impulse the
         * code wrote was 42 u/s = 0.9 u of height), so modes 0/2 delivered nothing.
         * The credit is now a cvar and defaults to 0: the pop pays its whole height. */
        float nativeCredit = (g_cvCS16PopNative != null) ? GetConVarFloat(g_cvCS16PopNative) : 0.0;
        if (nativeCredit < 0.0)
            nativeCredit = 0.0;
        /* Direct landing-tick jump with duck still held (modes 0/2): the engine's
         * un-crouch contributes CS16_POP_NATIVE on the detour host too, so credit it
         * to keep the 18 u tier.  The release-edge path (manual half-duck release)
         * uses the configured pop_native credit instead. */
        bool directLift = g_bCS16PopDirect[client];
        g_bCS16PopDirect[client] = false;
        float extraH = velMode ? hPop : (directLift ? (hPop - CS16_POP_NATIVE) : (hPop - nativeCredit));
        if (extraH < 0.0)
            extraH = 0.0;
        float impulsePop = SquareRoot(2.0 * gAcc * extraH) + gAcc * GetTickInterval() * 0.5;

        StoreToAddress(vzAddr, view_as<int>(impulsePop * scale), NumberType_Int32);
        g_iCS16JumpWrites++;
        g_iCS16PopJumps++;

        /* CJ/DCJ/MCJ (docs\62 §1.5): the count is of GROUND pops made before the
         * takeoff, so every delivered pop extends the run and stamps the time the
         * staleness window measures against. */
        /* Same staleness rule on the way in: a pop after a long walk starts a new
         * run of 1, it does not extend an old one.  Without this the count would
         * depend on how long the player wandered, which is not what "ground duck
         * count before the takeoff" means. */
        float winPop = (g_cvCS16DuckCountWindow != null) ? GetConVarFloat(g_cvCS16DuckCountWindow) : 2.0;
        if (winPop > 0.0 && g_iCS16DuckRun[client] > 0
            && (GetGameTime() - g_fCS16LastPopTime[client]) > winPop)
            g_iCS16DuckRun[client] = 0;
        g_iCS16DuckRun[client]++;
        g_fCS16LastPopTime[client] = GetGameTime();

        return MRES_Ignored;
    }

    /* cs2 ordinary jumps never take the cs1.6 impulse path. */
    if (!cs16Owns)
        return MRES_Ignored;

    /* Count-jump boost (docs\61 P2): a jump within CS16_DUCK_COUNT_WINDOW ticks of a
     * HALF-duck release leaves the ground with the lift's equivalent velocity on top
     * of the jump impulse -- the one vertical write this engine actually honours.
     *
     * Why here and not a free-standing lift: measured 2026-12-11 twice on the bed,
     * both a TeleportEntity origin raise and a bare m_vecVelocity write were undone
     * within the frame (z constant across 400-480 ms while the log showed vz=164.9).
     * The detour below is the write the engine keeps. This is also the shape of the
     * technique itself: the duck count pays out at the jump, not before it. */
    if (g_cvCS16DuckSlide != null && GetConVarBool(g_cvCS16DuckSlide) && g_cvCS16DuckLift != null)
    {
        int sinceRelease = GetGameTickCount() - g_iCS16DuckReleaseTick[client];
        bool fresh = (g_iCS16DuckReleaseTick[client] > 0 && sinceRelease >= 0
                      && sinceRelease <= CS16_DUCK_COUNT_WINDOW);

        /* Banked airborne counts pay here too, with or without a fresh ground
         * release: that is the stacking half of MCJ (count in the air, land, jump
         * with the counts on top).  Height adds up, one h per count. */
        int banked = (g_cvCS16DuckAir != null && GetConVarBool(g_cvCS16DuckAir))
                   ? g_iCS16DuckAirCounts[client] : 0;

        if (fresh || banked > 0)
        {
            float g = 800.0;
            ConVar gCv2 = FindConVar("sv_gravity");
            if (gCv2 != null)
                g = GetConVarFloat(gCv2);
            float hOne = GetConVarFloat(g_cvCS16DuckLift);
            int    counts = (fresh ? 1 : 0) + banked;
            float  h = hOne * float(counts);

            /* The number is a HEIGHT, not a velocity (measured 2026-12-11 23:41):
             * adding sqrt(2gh) to an existing jump gives vz 431.78 instead of
             * 262.07, i.e. an apex of 116 u instead of 43 -- +74 u for a setting
             * that says 18.  The lift has to solve for the velocity that raises the
             * apex by exactly h:  v1 = sqrt(v0^2 + 2gh).  With v0 = 262.07 and
             * h = 18 that is +50.2 u/s, apex 61 u. */
            float v0 = impulse * scale;
            if (v0 > 0.0)
            {
                float v1 = SquareRoot(v0 * v0 + 2.0 * g * h);
                float boost = v1 - v0;
                impulse += (scale != 0.0) ? (boost / scale) : 0.0;
            }
            /* Consumed: one duck count pays for one jump, so spam cannot stack it
             * from a single release.  A second count needs a second release. */
            g_iCS16DuckReleaseTick[client] = 0;
            if (banked > 0)
            {
                g_iCS16DuckAirCounts[client] = 0;
                g_iCS16DuckAirSpent[client] += banked;
            }
            g_iCS16DuckBoosts[client]++;
        }
    }

    StoreToAddress(vzAddr, view_as<int>(impulse * scale), NumberType_Int32);
    g_iCS16JumpWrites++;


    return MRES_Ignored;
}

/* Per-frame position channel + trace (docs\31 C-1).
 *
 * Why not PostThink: it runs once per usercmd and measured 1.1-2.0 times per
 * server frame on this build, while the engine refreshes the origin at the
 * frame boundary.  Sampling there produced a 1.5 s run where EVERY line said
 * dsp=0.00 while the player covered 358 u, and the extra calls also let a
 * doubled-frame delta inflate ppeak.  OnGameFrame fires exactly once per frame:
 * one sample, one line, and dsp finally means "units moved this frame / frame".
 *
 * The fields the model decides (edge multiplier, ground, duck, target, ceiling)
 * are stashed by PostThink for this handler to print. */
void CS16_OnGameFrame()
{
    for (int client = 1; client <= MaxClients; client++)
    {
        if (!IsClientInGame(client) || !IsPlayerAlive(client) || !CS16_ShouldTakeOver(client))
        {
            g_bCS16OriginValid[client] = false;
            continue;
        }

        /* MEASURED interval, not GetTickInterval().
         *
         * This is OnGameFrame -- a server FRAME, and a frame is not a tick.  When
         * the frame rate is below the tick rate one frame carries several movement
         * ticks, and dividing by the nominal tick interval then reports a multiple
         * of the real speed: K1 measured velocity peak 250.00 against position
         * peak 500.19, K9 83.25 against 150.05, both exactly 2x (docs\31 §8.7i). */
        float now = GetGameTime();
        float dt = (g_fCS16LastSample[client] > 0.0)
                 ? (now - g_fCS16LastSample[client])
                 : GetTickInterval();
        g_fCS16LastSample[client] = now;
        if (dt <= 0.0 || dt > 0.5)
            dt = GetTickInterval();

        float org[3];
        GetClientAbsOrigin(client, org);
        float dsp = 0.0;
        if (g_bCS16OriginValid[client])
        {
            float ddx = org[0] - g_fCS16LastOrigin[client][0];
            float ddy = org[1] - g_fCS16LastOrigin[client][1];
            float ddz = org[2] - g_fCS16LastOrigin[client][2];
            dsp = SquareRoot(ddx * ddx + ddy * ddy + ddz * ddz) / dt;

            float dvCeil = (g_cvCS16MaxVelocity != null) ? GetConVarFloat(g_cvCS16MaxVelocity) : 2000.0;
            /* ppeak is a RUNNING MAXIMUM, so a less accurate source still wins it:
             * with the hook on, this frame path kept overwriting the tick-accurate
             * value published by the movement hook and the judged peak stayed at
             * 2x the truth (K1: velocity 250.03 / position 500.19, docs\31 §8.7i).
             * The frame path is therefore a fallback for runs without the hook. */
            bool tickAccurate = (g_cvCS16VelHook != null && GetConVarBool(g_cvCS16VelHook));
            if (!tickAccurate && dsp > 0.0 && dvCeil > 0.0 && dsp <= dvCeil && dsp > g_fCS16PosPeak[client])
                g_fCS16PosPeak[client] = dsp;
        }
        /* docs\73 section 8.30: the air PATH is accumulated HERE, once per FRAME,
         * not in PostThink.  PostThink runs 1.1-2.0 times per frame and the reason the
         * position channel already lives in this callback applies verbatim: per-call
         * sampling quantised the path and left it one tick short on a third of the
         * records (path/len 0.968-0.984, geometrically impossible).  Frame deltas are
         * the same source `dsp` uses, so path and dsp cannot disagree. */
        if (g_bCS16OriginValid[client] && (GetEntityFlags(client) & FL_ONGROUND) == 0)
        {
            float phx = org[0] - g_fCS16LastOrigin[client][0];
            float phy = org[1] - g_fCS16LastOrigin[client][1];
            g_fCS16JumpAirPath[client] += SquareRoot(phx * phx + phy * phy);
        }

        g_fCS16LastOrigin[client][0] = org[0];
        g_fCS16LastOrigin[client][1] = org[1];
        g_fCS16LastOrigin[client][2] = org[2];
        g_bCS16OriginValid[client] = true;

    }
}
/* ---------------------------------------------------------------------------
 * Experimental velocity delivery: pre-hook CGameMovement::Friction.
 *
 * The movement reads its velocity from CMoveData+0x40 (disassembly in
 * docs\31 搂8.7d), and the entity's m_vecVelocity -- what PostThink writes -- is
 * a different store: closing the model on/off A/B moves the path speed by
 * -0.4 %, i.e. nothing.  A write in OnPlayerRunCmd was tried and failed too
 * (clamping the module to 60 u/s still let the player run 224.8).
 *
 * Friction is the first place each tick that READS that field, and `this` gives
 * us both pointers: [this+4] = player, [this+8] = CMoveData.  Rewriting +0x40
 * here is therefore the earliest write the movement cannot miss.
 *
 * Gated by cs16movement_vel_hook (0 = off, shipped behaviour).  Friction can run
 * more than once per move (ground/air/step branches); the write is idempotent,
 * so repeats are harmless and are only counted.
 * --------------------------------------------------------------------------- */
void CS16_VelHookSetup()
{
    Handle conf = LoadGameConfigFile("cs16movement");
    if (conf == null)
    {
        LogMessage("vel_hook: gamedata cs16movement.txt missing; velocity stays on the entity prop");
        return;
    }

    g_hCS16FricDetour = DHookCreateDetour(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Address);
    if (g_hCS16FricDetour == null ||
        !DHookSetFromConf(g_hCS16FricDetour, conf, SDKConf_Signature, "CS16_FullWalkMove"))
    {
        LogMessage("vel_hook: signature CS16_FullWalkMove missing from gamedata; velocity stays on the entity prop");
        CloseHandle(conf);
        g_hCS16FricDetour = null;
        return;
    }
    CloseHandle(conf);

    if (!DHookEnableDetour(g_hCS16FricDetour, false, CS16_OnFrictionPre))
    {
        LogMessage("vel_hook: pre detour install failed (DHooks?); velocity stays on the entity prop");
        g_hCS16FricDetour = null;
        return;
    }
    LogMessage("vel_hook: pre detour installed on CGameMovement::FullWalkMove (cs16 survivors only, cs16movement_vel_hook)");
}

/**
 * Read a float out of engine memory at a fixed offset.
 *
 * StoreToAddress/LoadFromAddress move raw bits, so the float has to be viewed
 * back as one; doing that inline at every offset is where a sign or a width gets
 * lost.  (Same access pattern as the CMoveData reads in docs\31 搂8.7d.)
 */
stock float CS16_LoadF(Address base, int off)
{
    return view_as<float>(LoadFromAddress(base + view_as<Address>(off), NumberType_Int32));
}



/* CJ / DCJ / MCJ (docs\62 §1.5, UQJumpstats 口径).
 *
 * These names describe a COUNT, not a height: CJ = one ground duck pop before
 * the takeoff, DCJ = two, MCJ = three or more ("ducks between 2 to infinity").
 * So the only thing the model has to get right is the run: extend it on every
 * delivered pop, consume it on the takeoff, and drop it when it went stale.
 *
 * Why the staleness window exists: without it, a player who pops once, walks
 * 200 u and then jumps would log a CJ he never did.  The window is a cvar
 * because "how long a pop still counts" is a judgement, not a constant. */
stock int CS16_ConsumeDuckRun(int client)
{
    int n = g_iCS16DuckRun[client];
    g_iCS16DuckRun[client] = 0;

    float window = (g_cvCS16DuckCountWindow != null) ? GetConVarFloat(g_cvCS16DuckCountWindow) : 2.0;
    if (window > 0.0 && n > 0 && (GetGameTime() - g_fCS16LastPopTime[client]) > window)
    {
        n = 0;
    }
    return n;
}

/** 0 = no pop (a normal jump), 1 = CJ, 2 = DCJ, 3 = MCJ. Anything above 3 stays
 * MCJ: the community says the count is unbounded (the WR is one). */
stock int CS16_DuckCountKind(int ducks)
{
    if (ducks >= 3)
        return 3;
    if (ducks < 0)
        return 0;
    return ducks;
}

stock void CS16_DuckCountName(int kind, char[] buf, int maxlen)
{
    switch (kind)
    {
        case 1:  strcopy(buf, maxlen, "CJ");
        case 2:  strcopy(buf, maxlen, "DCJ");
        case 3:  strcopy(buf, maxlen, "MCJ");
        default: strcopy(buf, maxlen, "NJ");
    }
}


/**
 * P1-13 (docs\41 section 5): the teardown this module never had.
 *
 * cs2movement has had a shutdown path for every detour since 0.4.x
 * (CS2M_MoveShutdownEngineSpeedHook / -DuckSpeedHook / -SustainHook).  This layer
 * installed two signature detours plus twelve per-slot probes and dropped them
 * without a word, so unloading the plugin left the engine's function pointers
 * patched.  Nothing crashed, because DHooks unwinds a detour when its owning plugin
 * unloads -- but "the extension cleans up after us" is a property of the extension,
 * not of this code, and that is exactly the assumption that becomes a crash the day
 * the teardown order or the extension version changes.
 *
 * Order: the twelve slot probes first (they hook arbitrary vtable entries and are
 * the most likely to fire during someone else's teardown), then the two signature
 * detours, then the flags so a later install can rebuild from scratch.
 */
void CS16_ShutdownHooks()
{
    /* docs\73: the jump-height constant is the one thing this module writes that OUTLIVES
     * the plugin -- it is a process-global double, not a hook handle.  Restoring it first
     * costs one store, cannot fail into a crash, and keeps two things true: a client that
     * unloads the plugin jumps like stock again, and the next OnPluginStart finds the stock
     * 57.0 it expects instead of our 45.0 (which it would otherwise accept as "the value
     * that was already there" and save as its own restore point). */
    CS16_JumpHeightApply(false);


    int detours = 0;
    if (g_hCS16JumpDetour != null)
    {
        DHookDisableDetour(g_hCS16JumpDetour, true, CS16_OnJumpImpulsePost);
        g_hCS16JumpDetour = null;
        detours++;
    }
    if (g_hCS16FricDetour != null)
    {
        DHookDisableDetour(g_hCS16FricDetour, false, CS16_OnFrictionPre);
        g_hCS16FricDetour = null;
        detours++;
    }

    /* PrintToServer, not LogMessage: this runs while the plugin is being torn down,
     * and the SM log sink is not reliable that late (measured: a LogMessage here was
     * silently dropped while the sibling CS2M_OnPluginEnd PrintToServer lines came
     * through). The console is what an operator reads during a reload anyway. */
    PrintToServer("[CS2Unified] CS16-SHUTDOWN detours=%d (jump=%d walk=%d)",
                  detours,
                  (g_hCS16JumpDetour == null) ? 1 : 0,
                  (g_hCS16FricDetour == null) ? 1 : 0);
}


public MRESReturn CS16_OnFrictionPre(Address pThis)
{
    if (g_cvCS16VelHook == null || !GetConVarBool(g_cvCS16VelHook))
        return MRES_Ignored;

    /* DHooks hands a THISCALL detour the `this` pointer as the FIRST CALLBACK
     * ARGUMENT when it was created with ThisPointer_Address -- not through
     * DHookGetParam.  Measured 2026-12-09: DHookGetParam(hParams,1) is 0 here
     * (fseen=3487, fthis=0), which is why the first version of this callback
     * never did anything.  CGameMovement::FullWalkMove has the same layout as
     * Friction: [this+4] = player, [this+8] = CMoveData. */
    if (pThis == Address_Null)
        return MRES_Ignored;

    Address pPlayer = view_as<Address>(LoadFromAddress(pThis + view_as<Address>(4), NumberType_Int32));
    Address pMv     = view_as<Address>(LoadFromAddress(pThis + view_as<Address>(8), NumberType_Int32));
    if (pPlayer == Address_Null || pMv == Address_Null)
        return MRES_Ignored;

    int client = CS16_ClientFromPlayerAddress(pPlayer);
    if (client > 0)
    {
        /* Q1 (docs\39): one entry per engine step for THIS client.  Counted before
         * the model gate on purpose -- the question is how often the engine calls
         * this, not how often we then act on it. */
    }
    if (client < 1 || client > MaxClients)
        return MRES_Ignored;
    if (!CS16_ShouldTakeOver(client) || !g_bCS16VelValid[client])
        return MRES_Ignored;

    /* ---- delivery servo (docs\31 搂8.7f) --------------------------------
     * CMoveData+0x9C..0xA4 is the move's own origin and this entry runs once
     * per tick before anything moves: the delta between two entries is the
     * displacement the engine produced last tick -- the quantity the model is
     * judged on, and the only one that cannot lie about what the engine did.
     * Comparing it with the horizontal speed we wrote turns "engine friction +
     * engine acceleration" into ONE measured factor instead of a second
     * movement implementation that would have to stay in sync forever. */
    float pos[3];
    pos[0] = CS16_LoadF(pMv, 0x9C);
    pos[1] = CS16_LoadF(pMv, 0xA0);
    pos[2] = CS16_LoadF(pMv, 0xA4);

    float dt = GetTickInterval();
        if (g_bCS16VelPosValid[client] && dt > 0.0)
    {
        float dx = pos[0] - g_fCS16VelPos[client][0];
        float dy = pos[1] - g_fCS16VelPos[client][1];
        float dsp = SquareRoot(dx * dx + dy * dy) / dt;

        /* Publish the same figure the servo uses as the judged position peak.
         *
         * OnGameFrame cannot do this: it is a FRAME callback, so its interval is
         * not the tick and its peak came out at a multiple of the real speed
         * (K1: velocity 250.73 vs position 501.58; K9: 83.25 vs 150.05).  This
         * hook runs exactly once per movement tick with the exact interval and
         * the move's own origin pair, which is why `dsp` here has always agreed
         * with the arithmetic (docs\31 §8.7i). */
        float pvCeil = (g_cvCS16MaxVelocity != null) ? GetConVarFloat(g_cvCS16MaxVelocity) : 2000.0;
        if (dsp > 0.0 && dsp <= pvCeil && dsp > g_fCS16PosPeak[client])
            g_fCS16PosPeak[client] = dsp;

        /* Only MOTION is a sample: a teleport, a respawn or a
         * level start moves the player far more than one tick of running can. */
        float limit = g_fCS16VelWrote[client] * 4.0 + 50.0;
        if (g_fCS16VelWrote[client] > 20.0 && dsp > 0.0 && dsp <= limit)
        {
            float q = dsp / g_fCS16VelWrote[client];
            if (q > 0.05 && q < 20.0)
            {
                float prev = g_fCS16VelQ[client];
                if (prev <= 0.0)
                    prev = 1.0;
                /* Damped on purpose: friction alone is ~0.94 while the engine's
                 * accelerate term scales with the target, so the factor is NOT a
                 * constant; 0.25 settles inside ~10 ticks without chasing
                 * per-tick noise from a step, a landing or a wall. */
                g_fCS16VelQ[client] = prev + 0.25 * (q - prev);
                g_fCS16VelDsp[client] = dsp;
            }
        }
    }
    g_fCS16VelPos[client][0] = pos[0];
    g_fCS16VelPos[client][1] = pos[1];
    g_fCS16VelPos[client][2] = pos[2];
    g_bCS16VelPosValid[client] = true;

    /* The engine's own speed licence, written at the same point (docs\31 搂8.7f).
     *
     * A first attempt at this channel only wrote the velocity, and the measured
     * displacement saturated at 220 u/s whatever was written (2026-12-09:
     * wrote 298 -> dsp 240 with cs2movement_engine_speed on, wrote 625 -> dsp
     * 220 with it off).  220 is the L4D2 survivor's own run speed, so the
     * binding constraint was not friction at all: the movement clamps what we
     * wrote to the player's max speed.  The CS 1.6 model needs 250 (knife) and
     * 320 (prestrafe ceiling), so the licence has to travel with the velocity.
     *
     * player+0x1FFC is m_flMaxspeed (the same field cs2movement_engine_speed
     * pokes from CPlayerMove::SetupMove) and CMoveData+0x3C is the move's copy
     * of it; both are set so an engine that re-derives one from the other still
     * lands on the model's value. */
    float emax = g_fCS16LastMax[client];
    if (emax > 0.0)
    {
        StoreToAddress(pPlayer + view_as<Address>(0x1FFC), view_as<int>(emax), NumberType_Int32);
        StoreToAddress(pMv + view_as<Address>(0x3C), view_as<int>(emax), NumberType_Int32);
    }

    float gain = 1.0;

    /* Horizontal only.  The vertical component stays engine-owned (gravity, the
     * jump impulse) and K4/K8 are judged on it -- scaling it would contaminate
     * the very measurements this channel exists to serve.
     *
     * docs\39 §4.3: this hook runs once per ENGINE STEP, so the value written
     * here must belong to THIS tick when the model has already produced one.
     * Falling back to lastVel is the one-tick-late case (a step that arrives
     * before PostThink of its own tick), and the two agree whenever the model
     * integrated on the same tick -- which is the normal case, so the switch
     * cannot silently change the shipped trajectory.
     *
     * The VERTICAL IS NOT WRITTEN AT ALL (measured 2026-12-10 22:00).  The old
     * line stored the model's copy of vz back into mv+0x48; with the model now
     * integrating once per tick that copy is one step stale by the time the
     * second sub-step reads it, so the engine's gravity for that step was
     * reverted and the flight lasted 52 ticks instead of the 43 the impulse
     * predicts (kz tdt=0.8125 s vs 0.670 s, len 210 u).  Ownership says it
     * anyway: mv+0x48 is the engine's, this channel is the horizontal one. */
    float srcX = g_fCS16LastVel[client][0];
    float srcY = g_fCS16LastVel[client][1];
    if (g_bCS16WantValid[client] && g_iCS16WantTick[client] == GetGameTickCount())
    {
        srcX = g_fCS16Want[client][0];
        srcY = g_fCS16Want[client][1];
    }

    float vx = srcX * gain;
    float vy = srcY * gain;

    StoreToAddress(pMv + view_as<Address>(0x40), view_as<int>(vx), NumberType_Int32);
    StoreToAddress(pMv + view_as<Address>(0x44), view_as<int>(vy), NumberType_Int32);
    /* mv+0x48 is deliberately NOT written: the vertical belongs to the engine
     * (see the note above).  kz tdt is the instrument that would catch it if a
     * future change starts moving the flight time again. */

    return MRES_Ignored;
}
