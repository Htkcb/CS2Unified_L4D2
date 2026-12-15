/**
 * cs2movement_api.sp -- the small accessors the management layer still needs
 * (docs/53 7.11).
 *
 * WHY THESE ARE PLAIN FUNCTIONS AND NOT NATIVES
 * ---------------------------------------------
 * They are the inside half of the contract: the package entry publishes the
 * same names as natives (cs2movement.sp), and this file is the only place the
 * values can be read without crossing a plugin boundary.  Since 1.0.42 this
 * source is compiled ONLY into cs2movement.smx -- the unified build no longer
 * includes it (docs\54 D15; `verify` pins that).  Keeping it separate from the
 * entry is what lets the entry stay a pure registration/dispatch file.
 *
 * WHAT IS LEFT, AND WHY EACH ONE IS REAL
 * --------------------------------------
 * After the status text moved out (1.0.40), the management layer still touched
 * six engine globals.  Each of these replaces one, and none of them is a counter
 * that only a status line wanted:
 *
 *   g_bCheckParamsReady   the layer table's `why=hook-unarmed` and the slide-gate
 *                         line -- "enable=1 but the hook never armed" is the case
 *                         that costs hours, so it has to stay answerable;
 *   g_iCS16State[i]       the layer table's degraded state: a client stuck in
 *                         FAILSAFE is on native movement against its will;
 *   g_eCS16Model[client]  the menu's model row has to show what is current;
 *   g_mWeaponSpeeds       the per-weapon speed table (read, and written by the
 *                         weapon sub-page, which persists the file itself).
 *
 * The weapon table is the one with a subtlety: management used to CREATE the
 * StringMap when it was null (`if (g_mWeaponSpeeds == null) new StringMap()`).
 * That meant a management-only server could hand the movement layer an empty
 * table that looked loaded.  The setter below creates it too, but only when an
 * edit actually arrives -- which cannot happen before the table has been read.
 */

#pragma semicolon 1
#pragma newdecls required

bool CS2M_CheckParamsReady()
{
    return g_bCheckParamsReady;
}

/* -1 for an index outside the client range, so a caller that forgets to check
 * gets something obviously wrong instead of a plausible 0 (IDLE). */
int CS16_StateOf(int client)
{
    if (client < 1 || client > MaxClients)
        return -1;
    return g_iCS16State[client];
}

int CS16_ModelOf(int client)
{
    if (client < 1 || client > MaxClients)
        return -1;
    return view_as<int>(g_eCS16Model[client]);
}

/* Lookup with "absent" as a first-class answer, because the management layer has
 * its own shipped default per class and must be able to tell "the table says X"
 * from "the table has no opinion".  CS2M_MoveWeaponSpeed already exists but
 * falls back to base_speed, which is a different question. */
bool CS2M_WeaponSpeedLookup(const char[] cls, float &speed)
{
    if (g_mWeaponSpeeds == null)
        return false;

    char value[32];
    if (!g_mWeaponSpeeds.GetString(cls, value, sizeof(value)))
        return false;

    speed = StringToFloat(value);
    return true;
}

void CS2M_SetWeaponSpeed(const char[] cls, float speed)
{
    if (g_mWeaponSpeeds == null)
        g_mWeaponSpeeds = new StringMap();

    char value[32];
    Format(value, sizeof(value), "%.4f", speed);
    g_mWeaponSpeeds.SetString(cls, value);
}
