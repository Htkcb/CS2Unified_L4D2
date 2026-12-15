/**
 * cs2movement_status.sp -- the movement package's own status text (docs/53 7.10).
 *
 * WHY THIS IS A SEPARATE FILE, NOT PART OF THE PACKAGE ENTRY
 * ---------------------------------------------------------
 * It is only ever compiled into cs2movement.smx (docs\54 D15): the entry's
 * includes are pinned and `verify` fails if a cs2u_* file or cs2unified.sp
 * compiles this source.  It stays its own file for the practical reason that
 * made it one -- the entry owns natives and lifecycle, this owns text -- and it
 * sits BEFORE cs2movement_api.sp in the entry's include list because the status
 * block calls those accessors.
 *
 * WHY IT EXISTS AT ALL
 * --------------------
 * Seven lines of sm_cs2u_status output used to be formatted in the management
 * layer, which meant that layer read twelve movement globals across the very
 * boundary this split is about.  The layer that owns the counters now owns the
 * sentence, and the management layer calls one function.
 *
 * The format strings are copied VERBATIM from cs2u_core.sp on purpose: docs/24
 * declares the status fields a contract, so rewording one here would silently
 * change the contract, and a reader comparing the two files would have no way to
 * tell which copy is the truth.
 */

#pragma semicolon 1
#pragma newdecls required

/* Duplicate of CS2U_Reply's body, not a new convention: the prefix and the
 * chat/console choice must stay identical while the two functions sit in
 * different files (and, after stage C, different plugins). */
stock void CS2M_StatusReply(int client, const char[] fmt, any ...)
{
    char buf[512];
    VFormat(buf, sizeof(buf), fmt, 3);
    if (client > 0 && IsClientInGame(client))
        PrintToChat(client, "%s %s", CS2U_PREFIX, buf);
    else
        PrintToServer("%s %s", CS2U_PREFIX, buf);
}

/* Same shape as CS2U_CvInt/CvFloat -- and now the same implementation: these
 * delegate to cs2movement_constants.inc so the "missing ConVar reads as 0"
 * rule exists once (docs\54 D12).  The status command must survive a server
 * whose config failed to load -- that is precisely when someone runs it. */
stock int CS2M_StatusCvInt(const char[] name)
{
    return CS2_CvInt(name);
}

stock float CS2M_StatusCvFloat(const char[] name)
{
    return CS2_CvFloat(name);
}

void CS2M_PrintStatus(int client)
{
    CS2M_StatusReply(client, "movement: enable=%d engine=%d duck=%d air_jump=%d sustain=%d slide=%d maxspeed=%.1f",
             CS2M_StatusCvInt("cs2movement_enable"),
             CS2M_StatusCvInt("cs2movement_engine_speed"),
             CS2M_StatusCvInt("cs2movement_duck_speed"),
             CS2M_StatusCvInt("cs2movement_air_jump_speed"),
             CS2M_StatusCvInt("cs2movement_lowspeed_sustain"),
             CS2M_StatusCvInt("cs2movement_crouch_slide"),
             CS2M_StatusCvFloat("cs2movement_maxspeed"));

    /* P1-2: which fast path answered the per-player cap (arg / self / scan), and
     * how many non-survivor writes the team gate refused. */
    CS2M_StatusReply(client, "engine cap: hits=%d arg=%d self=%d scan=%d skipped_non_survivor=%d",
             g_iEngineSpeedHits, g_iEngineSpeedArgHits,
             g_iEngineSpeedSelfHits, g_iEngineSpeedScanHits, g_iSkipNotSurvivor);

    /* docs\44 §4: the licence PRE path stands down while IN_SPEED is held;
     * walk_skips is the only direct evidence that the branch ran. */
    CS2M_StatusReply(client, "licence: pre=%d writes=%d walk_skips=%d",
             CS2M_StatusCvInt("cs2movement_licence_pre"), g_iLicencePreWrites, g_iLicencePreWalkSkips);

    /* The one thing that CANNOT be per-team: the engine's own physics cvars. */
    CS2M_StatusReply(client, "global physics: apply_global=%d accel=%.2f friction=%.2f stopspeed=%.1f airaccel=%.1f gravity=%.0f maxvel=%.0f (engine-wide -> infected follow these too; sv_maxspeed is never written)",
             CS2M_StatusCvInt("cs2movement_apply_global"),
             CS2M_StatusCvFloat("sv_accelerate"), CS2M_StatusCvFloat("sv_friction"),
             CS2M_StatusCvFloat("sv_stopspeed"), CS2M_StatusCvFloat("sv_airaccelerate"),
             CS2M_StatusCvFloat("sv_gravity"), CS2M_StatusCvFloat("sv_maxvelocity"));

    /* Crouch slide effectiveness: cvar on is not "a slide can start". */
    char clientSlide[96];
    CS2M_MoveSlideClientStatus(clientSlide, sizeof(clientSlide));
    CS2M_StatusReply(client, "slide: cvar=%d ready=%d duck_layer=%d hook=%d time=%.2f min_speed=%.1f starts=%d writes=%d last_client=%d v0=%.2f ceil=%.2f %s",
             CS2M_MoveCrouchSlideEnabled() ? 1 : 0,
             CS2M_MoveCrouchSlideReady() ? 1 : 0,
             CS2M_MoveDuckSpeedEnabled() ? 1 : 0,
             g_bCheckParamsReady ? 1 : 0,
             CS2M_StatusCvFloat("cs2movement_crouch_slide_time"),
             CS2M_StatusCvFloat("cs2movement_crouch_slide_min_speed"),
             g_iSlideStarts, g_iSlideWrites, g_iSlideLastClient,
             g_fSlideLastV0, g_fSlideLastCeil, clientSlide);

    /* Water depth: "switch on" is not "effect visible". */
    CS2M_StatusReply(client, "water: enable=%d slowdown=%.3f ankle=%.3f waist=%.3f eyes=%.3f caps=%d (survivors only, needs weapon_speed_mode 1)",
             CS2M_StatusCvInt("cs2movement_water_enable"),
             CS2M_StatusCvFloat("cs2movement_water_slowdown"),
             CS2M_WaterFactorForLevel(1),
             CS2M_WaterFactorForLevel(2),
             CS2M_WaterFactorForLevel(3),
             g_iWaterCaps);
}

void CS16_PrintStatus(int client)
{
    char buf[192];
    CS16_ModelStatus(buf, sizeof(buf));
    CS2M_StatusReply(client, "%s", buf);
}

/* The one counter the management layer still needs: the team-gate line mixes a
 * feel counter with this one, so that line stays in management and asks for the
 * number instead of for the whole paragraph. */
int CS2M_MoveSkipNotSurvivor()
{
    return g_iSkipNotSurvivor;
}
