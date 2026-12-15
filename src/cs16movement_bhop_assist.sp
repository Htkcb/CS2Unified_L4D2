/**
 * cs16movement_bhop_assist.sp -- the local-page bhop switches on the cs2 path.
 *
 * 1.0.75 (player-release).  The two local-page switches
 *   cs16movement_bhop_hold / cs16movement_bhop_auto
 * are read by CS16_OnRunCmd when the cs1.6 model owns the client.  The cs2
 * model never reaches that function (cs2unified dispatches it to
 * CS2UE_OnPlayerRunCmd -> Native_CS2M_OnPlayerRunCmd), so this file carries the
 * SAME landing -> release-half -> press-half machine for that path.
 *
 * Why two commands: the engine only jumps on a 0 -> 1 IN_JUMP edge, so writing
 * IN_JUMP while the player still holds it changes nothing (docs\71 section 5.3).
 * With the key held through a landing the assist therefore clears the bit on
 * the first command after the landing and sets it on the next one.
 *
 * Timing: this helper is called BEFORE the cs2 movement runs, so at command L+1
 * the flags still describe the start of L (air) and the end of L (ground).  The
 * landing is detected from that transition and the buttons remembered from L
 * are used for the arm test, exactly as CS16_OnPostThink arms on the landing
 * tick from g_iCS16Buttons (captured at the start of CS16_OnRunCmd).
 *
 * Scope and hold conditions are the same as the cs1.6 path:
 *   - either switch armed, and the player's own IN_JUMP was down on the
 *     landing command, arms the pair;
 *   - both halves re-read the switches, and the press half is cancelled when
 *     the key was released in between;
 *   - the pair is only driven while the cs2 movement model is enabled for a
 *     live survivor (the caller gates that).
 * cs2movement_autobhop is a different cvar and is deliberately not read here.
 */

#if defined _cs16movement_bhop_assist_included
 #endinput
#endif
#define _cs16movement_bhop_assist_included

#pragma semicolon 1
#pragma newdecls required

void CS16_BhopAssistReset(int client)
{
    if (client < 1 || client > MaxClients)
        return;
    g_iCS2BhopEdge[client] = 0;
    g_bCS2BhopLastGround[client] = false;
    g_bCS2BhopGroundValid[client] = false;
    g_iCS2BhopLastButtons[client] = 0;
    g_iCS2AssistRawButtons[client] = 0;
    g_bCS2DuckHeld[client] = false;
    g_iCS2DuckStartTick[client] = 0;
    g_bCS2PopRequest[client] = false;
    g_bCS2AutoPopRequest[client] = false;
    g_bCS2PopLastGround[client] = false;
    g_bCS2PopGroundValid[client] = false;
    g_iCS2PopLastButtons[client] = 0;
}

/* Returns true when the button mask was changed and the caller must report
 * Plugin_Changed (even if the cs2 movement layer itself changed nothing).
 *
 * 1.0.85: the first cs2 implementation (1.0.75) copied the cs1.6 two-command
 * pair (clear on the first ground command, press on the second).  On cs1.6 the
 * pair's ground ticks are friction-free because CS16_Friction honours
 * g_bCS16BufferJump; the cs2 movement model has no such skip, so the extra
 * grounded command killed the landing speed ("崴脚") and the jump felt like a
 * crouched landing.  The cs2 path now RELEASES the jump bit while airborne and
 * lets the landing command be the fresh press: the engine jumps immediately on
 * the landing tick, so no grounded friction tick is spent.  Only when the
 * switch was enabled mid-air (no cleared previous command) does it fall back to
 * the old clear/press pair once. */
bool CS16_BhopAssistCs2(int client, int &buttons)
{
    if (client < 1 || client > MaxClients)
        return false;
    if (!IsClientInGame(client) || !IsPlayerAlive(client))
    {
        CS16_BhopAssistReset(client);
        return false;
    }

    bool nowGround = (GetEntityFlags(client) & FL_ONGROUND) != 0;
    /* 1.0.86: judge "the player is holding jump" from the raw input, never from
     * buttons a previous helper (pop) already injected IN_JUMP into. */
    bool preHeld = (g_iCS2AssistRawButtons[client] & IN_JUMP) != 0;
    int preButtons = g_iCS2AssistRawButtons[client];
    bool armed = (g_cvCS16BhopAuto != null && GetConVarBool(g_cvCS16BhopAuto))
              || (g_cvCS16BhopHold != null && GetConVarBool(g_cvCS16BhopHold));
    bool landing = g_bCS2BhopGroundValid[client] && !g_bCS2BhopLastGround[client] && nowGround;
    bool changed = false;

    if (g_iCS2BhopEdge[client] == 2)
    {
        /* Fallback pair's second command: the previous ground command cleared
         * the bit, so the client's held key is now the fresh press edge. */
        g_iCS2BhopEdge[client] = 0;
        if (armed && preHeld)
        {
            buttons |= IN_JUMP;
            g_iCS2BhopFires++;
        }
    }
    else if (armed && preHeld)
    {
        if (!nowGround)
        {
            /* Airborne: clear the held jump so the landing command is a fresh
             * press.  Releasing in the air never triggers a jump by itself. */
            buttons &= ~IN_JUMP;
            changed = true;
            g_iCS2BhopEdge[client] = 1;
        }
        else if (landing)
        {
            if (g_iCS2BhopEdge[client] == 1)
            {
                /* The previous air command was cleared: the client's IN_JUMP is
                 * an edge on this landing command, so the engine jumps now,
                 * before any ground friction is applied. */
                g_iCS2BhopEdge[client] = 0;
                g_iCS2BhopFires++;
            }
            else
            {
                /* Switch enabled mid-air: one clear now, press next command. */
                buttons &= ~IN_JUMP;
                changed = true;
                g_iCS2BhopEdge[client] = 2;
            }
        }
    }
    else
    {
        if (!armed || (landing && !preHeld))
            g_iCS2BhopEdge[client] = 0;
    }

    g_bCS2BhopLastGround[client] = nowGround;
    g_bCS2BhopGroundValid[client] = true;
    g_iCS2BhopLastButtons[client] = preButtons;
    return changed;
}
