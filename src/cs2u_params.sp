/**
 * cs2u_params.sp -- the managed parameter table.
 *
 * Every value the menu may change is declared here exactly once, with its type,
 * range, required admin access and a small candidate list for the menu. All
 * writes go through CS2U_ParamSet(), which validates BEFORE touching the ConVar,
 * so a rejected menu item never leaves a half-applied value behind.
 *
 * Group 0 = feel (cs2feel_*), group 1 = movement (cs2movement_*),
 * group 3 = injury, group 4 = water.  Groups drive menu ordering and header
 * text only; the context a row renders in is decided by cs2u_layout.sp.
 */

#if defined _cs2u_params_included
 #endinput
#endif
#define _cs2u_params_included

/* PARAM_GROUP_* are declared in cs2u_shared.sp. */

void CS2U_ParamsInit()
{
    g_iParamCount = 0;

    /* ---- feel (cs2feel 0.5.7-m11) ---------------------------------------- */
    int p;
    p = CS2U_ParamAdd("cs2feel_enable", "Feel master switch", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_recoil_mode", "Recoil mode (0 native / 1 CS2 sequence)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_recoil_scale", "Recoil scale", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 3.0);
    CS2U_ParamCand(p, "0.5"); CS2U_ParamCand(p, "1.0"); CS2U_ParamCand(p, "1.5"); CS2U_ParamCand(p, "2.4");

    /* 1.0.57: upper bound 2.0 -> 3.0.  The 多人 profile sets view = 2.400 on
     * purpose (camera lifted to the bullet amplitude so ratio = 0 and what you
     * see is what you hit), and the 2.0 cap rejected it in game
     * ("cs2feel_recoil_view_scale = 2.400 is outside [0.0000, 2.0000]",
     * owner screenshot 2026-12-12 19:31).  The ConVar itself already allows 10.
     * 1.0.81: 3.0 -> 5.0 -- the CS2 preset bullet is 4.1993 (docs\82), and the
     * 多人 preset lifts the view to that same amplitude (view = 4.199). */
    p = CS2U_ParamAdd("cs2feel_recoil_view_scale", "Recoil view (camera) scale", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 5.0);
    CS2U_ParamCand(p, "0.055"); CS2U_ParamCand(p, "0.1"); CS2U_ParamCand(p, "0.5"); CS2U_ParamCand(p, "1.0");
    CS2U_ParamCand(p, "1.6");   /* CS2 / 多人 camera anchor; was missing -> click jumped to 0.055 */

    p = CS2U_ParamAdd("cs2feel_ballistics_mode", "Ballistics mode (0 native / 1 CS2 pitch)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_ballistics_scale", "Ballistics scale (negative = split)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, -2.0, 3.0);
    CS2U_ParamCand(p, "-0.10"); CS2U_ParamCand(p, "0.0"); CS2U_ParamCand(p, "1.0"); CS2U_ParamCand(p, "1.6246");
    CS2U_ParamCand(p, "2.4");   /* 1.6246 = CS2 bullet/camera-1; current CS2 preset must be a candidate */

    p = CS2U_ParamAdd("cs2feel_ballistics_yaw", "Ballistics yaw sway", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_spread_mode", "Spread mode (0 pass-through / 1 provisional)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_spread_scale", "Spread scale (mode 1 only)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.1, 3.0);
    CS2U_ParamCand(p, "0.5"); CS2U_ParamCand(p, "1.0"); CS2U_ParamCand(p, "1.5");

    p = CS2U_ParamAdd("cs2feel_spread_move", "Spread movement term", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2feel_spread_posture", "Spread posture term", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* 2026-11-02: trajectory mode.  0 = auto (policy over connected clients),
     * 1 = single-player (server-side split; whether the lying decals are visible
     * is the CLIENT's own stock switch r_decals, see docs\69), 2 = multiplayer
     * (matched server: every client sees the same bullets, camera = ballistics,
     * so no client can be "seeing something else than it hits"). */
    p = CS2U_ParamAdd("cs2u_bmode", "Trajectory mode (0 auto / 1 single / 2 multi / 3 climb)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_FEEL, 0.0, 3.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1"); CS2U_ParamCand(p, "2"); CS2U_ParamCand(p, "3");

    /* ---- movement (cs2movement 0.5.3) ------------------------------------ */
    /* 1.0.45 (docs\56): the single server-wide movement source. Managed on purpose:
     * the persisted table already carries every managed cvar, so putting it here is
     * what makes "point at one and it stays" true without a second save path. The
     * root row writes THIS value and then calls CS2U_ApplyMovementSource() to fan it
     * out onto the two package enables. */
    p = CS2U_ParamAdd("cs2u_movement_source", "Movement source (0 vanilla / 1 cs2 / 2 cs1.6)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 2.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1"); CS2U_ParamCand(p, "2");

    /* 1.0.46 (docs\65 §7): cs2movement_enable is NOT a managed parameter any more.
     * The movement source (cs2u_movement_source, right above) is the ONE switch that
     * decides which model runs, and CS2U_ApplyMovementSource() already fans it onto
     * this cvar.  A second row that writes the same cvar is how the two surfaces
     * came to disagree: on the bed (2026-12-12 13:13) turning the cs1.6 switch off
     * from its own page made the layer dead, which hid the very row that had just
     * been flipped -- and 两层 enable 与 source 的存储值自此不一致。 */

    p = CS2U_ParamAdd("cs2movement_apply_global", "Apply global sv_* layer", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_engine_speed", "Per-player engine run speed", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_duck_speed", "Per-player duck speed", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_air_jump_speed", "CS2 air speed (opt-in)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_lowspeed_sustain", "Low-speed sustain (opt-in)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_crouch_slide", "Crouch slide (opt-in)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* Client half of the slide: writes the REPLICATED survivor_crouch_speed
     * down the same curve so client.dll predicts it too.  Enabled by the two
     * CS2 presets (cs2_competitive / cs2_full), plugin default 0.  The cvar is
     * global, so the implementation gates it to the unambiguous case (one
     * sliding survivor, no other survivor ducking). */
    p = CS2U_ParamAdd("cs2movement_crouch_slide_client", "Client-side slide (global cvar side effect)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* The two knobs that decide how far a slide travels.  0.20 s is the CS2
     * numeric equivalent (ln(215/73.1)/5.2 = 0.207 s -> 27.3 u); 0.10 is only
     * half of it.  L4D2 has no CS2-style duck transition and the client eats
     * the first tick or two of the slide, so the rendered slide reads shorter
     * than the configured one.  Feel-tier history: 0.45 (2026-11-03), 0.35
     * (1.0.16), and since 1.0.17 both presets ship 0.20 -- the CS2 numeric
     * tier.  0.60 is the cycle's upper bound (0.70 retired in 1.0.16). */
    p = CS2U_ParamAdd("cs2movement_crouch_slide_time", "Crouch slide decay time (0.20 = CS2 numeric)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.02, 2.0);
    CS2U_ParamCand(p, "0.10"); CS2U_ParamCand(p, "0.20"); CS2U_ParamCand(p, "0.30"); CS2U_ParamCand(p, "0.35"); CS2U_ParamCand(p, "0.40"); CS2U_ParamCand(p, "0.45"); CS2U_ParamCand(p, "0.50"); CS2U_ParamCand(p, "0.60");

    p = CS2U_ParamAdd("cs2movement_crouch_slide_min_speed", "Crouch slide minimum start speed", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1000.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "50"); CS2U_ParamCand(p, "100"); CS2U_ParamCand(p, "150");

    p = CS2U_ParamAdd("cs2movement_crouch_enable", "Crouch model", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_maxspeed", "Per-player speed cap (0.4.8)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ROOT, PARAM_GROUP_MOVE, 50.0, 1000.0);
    CS2U_ParamCand(p, "150"); CS2U_ParamCand(p, "215"); CS2U_ParamCand(p, "230"); CS2U_ParamCand(p, "240"); CS2U_ParamCand(p, "320"); CS2U_ParamCand(p, "1000");

    p = CS2U_ParamAdd("cs2movement_weapon_speed_mode", "Weapon speed table (1 CS2 / 0 native)", PARAM_TYPE_INT, PARAM_ACCESS_ROOT, PARAM_GROUP_MOVE, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_duck_speed_min", "Duck speed floor (0 disables)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_MOVE, 0.0, 200.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "76");

    p = CS2U_ParamAdd("cs2movement_base_speed", "Fallback speed (unmapped weapons)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ROOT, PARAM_GROUP_MOVE, 50.0, 400.0);
    CS2U_ParamCand(p, "210"); CS2U_ParamCand(p, "220"); CS2U_ParamCand(p, "230"); CS2U_ParamCand(p, "240"); CS2U_ParamCand(p, "250");

    /* ---- injury slowdown (movement 0.5.1) -------------------------------- */
    p = CS2U_ParamAdd("cs2movement_injury_enable", "Injury slowdown", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_injury_mode", "Mode (1 ratio / 0 absolute)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_injury_health", "Limp health threshold (0 engine)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 100.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "20"); CS2U_ParamCand(p, "40"); CS2U_ParamCand(p, "60");

    p = CS2U_ParamAdd("cs2movement_injury_speed", "Injury speed (u/s; 0 engine)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 500.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "85"); CS2U_ParamCand(p, "100"); CS2U_ParamCand(p, "132");

    p = CS2U_ParamAdd("cs2movement_injury_base", "Healthy base speed (ratio)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 500.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "210"); CS2U_ParamCand(p, "220"); CS2U_ParamCand(p, "230");

    p = CS2U_ParamAdd("cs2movement_injury_temp_health", "Count temp health", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_injury_adrenaline", "Adrenaline exempt", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_INJURY, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* ---- water-depth slowdown (movement 0.5.3) --------------------------- */
    /* Two parameters only: depth is a continuous ramp inside the layer
     * (factor = 1 - slowdown * level/3), not three hand-tuned tiers.  Capacity
     * is 40 and this lands on 39, so a third knob would fit -- but it would
     * also have to be re-tuned on every map instead of once. */
    p = CS2U_ParamAdd("cs2movement_water_enable", "Water slowdown", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_WATER, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2movement_water_slowdown", "Water slowdown strength (eye-deep)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_WATER, 0.0, 0.8);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "0.15"); CS2U_ParamCand(p, "0.25"); CS2U_ParamCand(p, "0.35"); CS2U_ParamCand(p, "0.50"); CS2U_ParamCand(p, "0.65");

    /* ---- visual aids (unified layer) ------------------------------------- */
    p = CS2U_ParamAdd("cs2u_tracer_enable", "Tracer / bullet path beam", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_VISUAL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    p = CS2U_ParamAdd("cs2u_tracer_width", "Tracer width", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_VISUAL, 0.5, 5.0);
    CS2U_ParamCand(p, "0.5"); CS2U_ParamCand(p, "1.0"); CS2U_ParamCand(p, "2.0");

    p = CS2U_ParamAdd("cs2u_tracer_life", "Tracer lifetime (seconds)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_VISUAL, 0.05, 1.0);
    CS2U_ParamCand(p, "0.1"); CS2U_ParamCand(p, "0.2"); CS2U_ParamCand(p, "0.4");

    /* ---- CS 1.6 movement model (1.0.20 / step 4) -------------------------
     * Published GoldSrc / CS 1.6 figures from docs/13 P1-P15; every value stays
     * UNVERIFIED until measured against the reference client.  default_model is
     * an int (0 baseline / 1 cs2 / 2 cs1.6) so it can live in this table. */
    /* 1.0.46 (docs\65 §7): cs16movement_enable left the table for the same reason as
     * cs2movement_enable -- the movement source owns it.  The page keeps the
     * per-player model row (act:model) and the twelve model knobs; "is the cs1.6
     * model running at all" is answered by 移动源, and by the layer table when the
     * source says cs1.6 but the enable still reads 0. */

    /* 1.0.46 (docs\65 §9): cs16movement_default_model is NOT a managed parameter any
     * more.  The movement source is a three-state switch (0 vanilla / 1 cs2 / 2 cs1.6)
     * that maps 1:1 onto this enum, so a second knob could only ever disagree with it --
     * measured 2026-12-12 14:26: `sm_cs2u_set cs16movement_default_model 1` while the
     * source said cs1.6 produced exactly the drift this page exists to remove.
     * CS2U_ApplyMovementSource() is the only writer; the cs1.6 package still owns the
     * ConVar itself (CreateConVar default 0), it is just not settable from the menu. */

    /* cs16movement_engine_cap RETIRED from the managed table (docs\81 section 10-11).
     * It was meant to leave prestrafe headroom on the per-player engine ceiling, but
     * the licence is now stated as the model RUN TARGET every tick (delivery = cap,
     * measured: 250 -> 250.0, 320 -> 268.4), so the knob cannot move anything an
     * admin can feel.  The ConVar is still declared by the cs1.6 package for the
     * bench (it still writes the m_flMaxspeed property); it is no longer offered in
     * the menu. */

    /* POP-MODE (docs\66 §5.6): two pops, switchable.  Managed on purpose -- this
     * is a behaviour choice a player notices, not a measurement knob. */
    /* The pop's master switch, ABOVE its shape: the owner went looking for
     * "where do I turn the duck pop on" and there was no row for it -- the
     * switch existed only as an sm_cvar, and a restart silently put it back to
     * 0 (which is exactly how "why did the duck pop stop working" happened
     * tonight, docs\66 §5.11).  Managed now, so it also persists. */
    p = CS2U_ParamAdd("cs16movement_duck_pop", "Duck pop (0 off / 1 on)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    p = CS2U_ParamAdd("cs16movement_duck_pop_mode", "Pop lift (0 disp 18u / 1 vel 37u / 2 CS16 18u chain)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 2.0);
    /* JUMP GRACE (docs\66 §5.9): the difficulty knob the owner wanted -- it
     * widens the engine's jump-timing test instead of refusing pops. */
    p = CS2U_ParamAdd("cs16movement_jump_buffer", "Jump buffer ticks (0 = strict)", PARAM_TYPE_INT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 32.0);
    /* Sparse ladder on purpose: 0 = strict, 8 = lenient default, 16 = very
     * generous.  Owner asked for 16 explicitly (2026-12-12). */
    if (p >= 0)
    {
        CS2U_ParamCand(p, "0");
        CS2U_ParamCand(p, "8");
        CS2U_ParamCand(p, "16");
        CS2U_ParamCand(p, "32");
    }
    p = CS2U_ParamAdd("cs16movement_accelerate", "Ground accel (P1)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 20.0);
    CS2U_ParamCand(p, "4.0"); CS2U_ParamCand(p, "5.0"); CS2U_ParamCand(p, "6.0");

    p = CS2U_ParamAdd("cs16movement_airaccelerate", "Air accel (P2)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 100.0);
    CS2U_ParamCand(p, "10.0"); CS2U_ParamCand(p, "12.0"); CS2U_ParamCand(p, "100.0");

    p = CS2U_ParamAdd("cs16movement_aircap", "Air wish cap (P3)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 100.0);
    CS2U_ParamCand(p, "30.0"); CS2U_ParamCand(p, "40.0"); CS2U_ParamCand(p, "100.0");

    p = CS2U_ParamAdd("cs16movement_friction", "Ground friction (P4)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 20.0);
    CS2U_ParamCand(p, "4.0"); CS2U_ParamCand(p, "5.0"); CS2U_ParamCand(p, "6.0");

    p = CS2U_ParamAdd("cs16movement_stopspeed", "Stop speed (P5)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 500.0);
    CS2U_ParamCand(p, "75"); CS2U_ParamCand(p, "80"); CS2U_ParamCand(p, "100");

    p = CS2U_ParamAdd("cs16movement_maxvelocity", "Max velocity (P9)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 8000.0);
    CS2U_ParamCand(p, "2000"); CS2U_ParamCand(p, "3500");

    p = CS2U_ParamAdd("cs16movement_jumpspeed", "Jump speed (P13)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 800.0);
    CS2U_ParamCand(p, "268.328"); CS2U_ParamCand(p, "270"); CS2U_ParamCand(p, "300");

    p = CS2U_ParamAdd("cs16movement_duckmult", "Duck multiplier (P15)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    CS2U_ParamCand(p, "0.333"); CS2U_ParamCand(p, "0.34"); CS2U_ParamCand(p, "0.5");

    p = CS2U_ParamAdd("cs16movement_weapons_enable", "Weapon table (P12)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* P6: multiplier only.  The edge TRIGGER is an approximation (physics.sp),
     * so this value being right is not the same as the behaviour being right. */
    p = CS2U_ParamAdd("cs16movement_edgefriction", "Edge friction (P6)", PARAM_TYPE_FLOAT, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 1.0, 4.0);
    CS2U_ParamCand(p, "1.0"); CS2U_ParamCand(p, "2.0"); CS2U_ParamCand(p, "3.0"); CS2U_ParamCand(p, "4.0");
    /* docs\71: the three 1.0.47 switches, back home.  They were registered in
     * PARAM_GROUP_LOCAL for four releases because the local-assists page owned them;
     * that page now carries four ASSIST switches (docs\71) and these three are cs1.6
     * model knobs, so the group follows the subject again.  Still default 0, still
     * ignored by nothing -- with them off the model is plain CS 1.6 (docs\62). */
    p = CS2U_ParamAdd("cs16movement_duck_slide", "Half-duck lift", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");
    p = CS2U_ParamAdd("cs16movement_duck_air", "Held duck counts in air", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");
    p = CS2U_ParamAdd("cs16movement_air_duck", "Air duck speed", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_CS16, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* ---- local-assists page (docs\65 §3.3 / docs\71) -----------------------
     * Four ASSIST switches the owner asked for by name, in two scopes each:
     *
     *     个人 / Personal（效果按玩家自己的按键门控）   全服 / Server-wide（一个值，所有人）
     *     自动连跳   cs16movement_bhop_hold             cs16movement_bhop_auto
     *     自动小跳   cs16movement_duck_pop_hold         cs16movement_duck_pop_auto
     *
     * REGISTRATION ORDER IS THE SHIPPED ORDER: CS2U_KeyGroup puts the two personal
     * keys in group 0 and the rest in group 1, and CS2U_AddOrderRows emits a header
     * when the group changes -- so the four had to be registered personal-first or
     * the page would open the personal header twice.
     *
     * Default 0 on all four is the contract, not a placeholder: a server that never
     * touches them behaves exactly like the previous release.  The two pop rows need
     * `cs16movement_duck_pop 1` (the pop itself, cs1.6 page) -- the page says so. */
    p = CS2U_ParamAdd("cs16movement_bhop_hold", "Hold-jump bhop", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_LOCAL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");
    p = CS2U_ParamAdd("cs16movement_duck_pop_hold", "Hold-duck pop", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_LOCAL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");
    p = CS2U_ParamAdd("cs16movement_bhop_auto", "Hold-jump bhop (all)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_LOCAL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");
    /* This one already existed as a cs16 ConVar (docs\66 §5.7) and was deliberately
     * kept out of the table because "presses for everyone on every landing" read as
     * misuse.  The owner asked for a 全服 switch by name (docs\71), so the SAME
     * ConVar becomes the server-wide row -- one behaviour, one name, no second switch
     * that could disagree with it. */
    p = CS2U_ParamAdd("cs16movement_duck_pop_auto", "Hold-duck pop (all)", PARAM_TYPE_BOOL, PARAM_ACCESS_ADMIN, PARAM_GROUP_LOCAL, 0.0, 1.0);
    CS2U_ParamCand(p, "0"); CS2U_ParamCand(p, "1");

    /* docs\71 moved the three 1.0.47 KZ switches OUT of this group and back to
     * PARAM_GROUP_CS16, where they belong: they are cs1.6 MODEL knobs (the old
     * "pay the lift into the jump" approach docs\61 P2 judged wrong, all default 0),
     * not assists.  Leaving them here cost the 全服 page 165 of its 300 columns and
     * pushed it onto a second page for rows the owner did not ask for -- and a group
     * IS a page in this menu (the rule the docs\65 §3.3 note about not borrowing
     * PARAM_GROUP_CS16 was protecting).  Their rows are still real, on the cs1.6 page.
     * See CS2U_ParamAddAll()'s cs16 block below for the registration itself. */
}

int CS2U_ParamAdd(const char[] cvar, const char[] label, int type, int access, int group, float minValue, float maxValue)
{
    if (g_iParamCount >= CS2U_MAX_PARAMS)
        return -1;

    int i = g_iParamCount++;
    strcopy(g_sParamCvar[i], CS2U_CVAR_LEN, cvar);
    strcopy(g_sParamLabel[i], sizeof(g_sParamLabel[]), label);
    g_iParamType[i] = type;
    g_iParamAccess[i] = access;
    g_iParamGroup[i] = group;
    g_fParamMin[i] = minValue;
    g_fParamMax[i] = maxValue;
    g_iParamCandCount[i] = 0;

    /* 2026-12-12 (docs\66 §5.10): every switch gets its candidate list HERE.
     *
     * It used to be nobody's job: CS2U_ParamCand() had zero callers, so
     * CS2U_ApplyParamCycle() found an empty list and returned without a word.
     * On the bed that is exactly "I click the menu row and nothing happens" --
     * the owner hit it on BOTH new cs1.6 rows (jump buffer and pop lift).
     *
     * Small ranges are enumerated 0..N; wider ones (jump buffer 0..16) register
     * their own sparse steps at the call site, because 0/8/16 is the useful
     * ladder and 0..16 one-at-a-time would be 17 clicks. */
    if (type == PARAM_TYPE_BOOL
        || (type == PARAM_TYPE_INT && (maxValue - minValue) <= 4.0))
    {
        char cand[24];
        for (int v = RoundToNearest(minValue); v <= RoundToNearest(maxValue); v++)
        {
            IntToString(v, cand, sizeof(cand));
            CS2U_ParamCand(i, cand);
        }
    }
    return i;
}

void CS2U_ParamCand(int idx, const char[] value)
{
    if (idx < 0 || idx >= g_iParamCount)
        return;
    if (g_iParamCandCount[idx] >= CS2U_MAX_CANDIDATES)
        return;
    /* 2026-12-15 (docs\87): call-site lists repeat values the adder already enumerates
     * (BOOL / small INT).  Keep one copy so a click never cycles through the same
     * value twice (and invalid stray values cannot sit in a 0/1 switch's list). */
    for (int c = 0; c < g_iParamCandCount[idx]; c++)
        if (StrEqual(g_sParamCand[idx][c], value, false))
            return;
    strcopy(g_sParamCand[idx][g_iParamCandCount[idx]], 24, value);
    g_iParamCandCount[idx]++;
}

int CS2U_ParamCount()
{
    return g_iParamCount;
}

int CS2U_ParamFind(const char[] cvar)
{
    for (int i = 0; i < g_iParamCount; i++)
        if (StrEqual(g_sParamCvar[i], cvar, false))
            return i;
    return -1;
}

bool CS2U_ParamCanEdit(int client, int idx)
{
    if (idx < 0 || idx >= g_iParamCount)
        return false;
    if (g_iParamAccess[idx] == PARAM_ACCESS_ROOT)
        return CS2U_IsRoot(client);
    return CS2U_IsAdmin(client);
}

bool CS2U_IsNumericString(const char[] value)
{
    int len = strlen(value);
    if (len == 0 || len > CS2U_VALUE_LEN - 1)
        return false;

    bool sawDigit = false;
    bool sawDot = false;
    for (int i = 0; i < len; i++)
    {
        char c = value[i];
        if (c == '-' && i == 0)
            continue;
        if (c == '.' && !sawDot)
        {
            sawDot = true;
            continue;
        }
        if (c < '0' || c > '9')
            return false;
        sawDigit = true;
    }
    return sawDigit;
}

bool CS2U_ParamValidate(int idx, const char[] value, float &parsed, char[] err, int errLen)
{
    parsed = 0.0;
    if (idx < 0 || idx >= g_iParamCount)
    {
        Format(err, errLen, "unknown parameter index");
        return false;
    }
    if (FindConVar(g_sParamCvar[idx]) == null)
    {
        Format(err, errLen, "ConVar %s is not registered", g_sParamCvar[idx]);
        return false;
    }
    if (!CS2U_IsNumericString(value))
    {
        Format(err, errLen, "'%s' is not a number for %s", value, g_sParamCvar[idx]);
        return false;
    }

    parsed = StringToFloat(value);
    if (parsed < g_fParamMin[idx] || parsed > g_fParamMax[idx])
    {
        Format(err, errLen, "%s = %s is outside [%.4f, %.4f]",
               g_sParamCvar[idx], value, g_fParamMin[idx], g_fParamMax[idx]);
        return false;
    }

    if (g_iParamType[idx] == PARAM_TYPE_BOOL && parsed != 0.0 && parsed != 1.0)
    {
        Format(err, errLen, "%s is a 0/1 switch, got %s", g_sParamCvar[idx], value);
        return false;
    }
    if (g_iParamType[idx] == PARAM_TYPE_INT)
    {
        float rounded = float(RoundToNearest(parsed));
        if (FloatAbs(parsed - rounded) > 0.0001)
        {
            Format(err, errLen, "%s is an integer, got %s", g_sParamCvar[idx], value);
            return false;
        }
    }
    return true;
}

/* 1.0.45 (docs\59): one place decides when an undo point is worth taking, because
 * there is only one write path.  See the globals for why it is tick-stamped and
 * why two callers suppress it. */
void CS2U_MaybeSnapshot()
{
    if (g_bSnapSuppressed)
        return;
    int tick = GetGameTickCount();
    if (tick == g_iSnapTick)
        return;
    CS2U_Snapshot();
    g_iSnapTick = tick;
}

bool CS2U_ParamSet(int idx, const char[] value, char[] err, int errLen)
{
    float parsed;
    if (!CS2U_ParamValidate(idx, value, parsed, err, errLen))
        return false;

    /* Snapshot BEFORE the write, so a rejected value never moves the undo point. */
    CS2U_MaybeSnapshot();

    ConVar cv = FindConVar(g_sParamCvar[idx]);
    if (cv == null)
    {
        Format(err, errLen, "ConVar %s is missing", g_sParamCvar[idx]);
        return false;
    }

    if (g_iParamType[idx] == PARAM_TYPE_FLOAT)
        SetConVarFloat(cv, parsed);
    else
        SetConVarInt(cv, RoundToNearest(parsed));

    return true;
}


void CS2U_ParamCurrent(int idx, char[] out, int maxlen)
{
    out[0] = '\0';
    if (idx < 0 || idx >= g_iParamCount)
        return;

    ConVar cv = FindConVar(g_sParamCvar[idx]);
    if (cv == null)
    {
        strcopy(out, maxlen, "MISSING");
        return;
    }

    if (g_iParamType[idx] == PARAM_TYPE_FLOAT)
    {
        /* SourceMod Format truncates float digits: 0.055f printed at %.3f becomes
         * "0.054" and 1.6246f becomes "1.624", which also broke the candidate
         * comparison (a row then re-selected the same value forever).  Round to
         * 4 decimals and trim trailing zeros: 0.055 / 1 / 1.6 / 1.6246. */
        float v = GetConVarFloat(cv);
        v += (v >= 0.0 ? 0.00005 : -0.00005);
        char tmp[32];
        Format(tmp, sizeof(tmp), "%.4f", v);
        int n = strlen(tmp);
        while (n > 0 && tmp[n - 1] == '0') n--;
        if (n > 0 && tmp[n - 1] == '.') n--;
        tmp[n] = '\0';
        strcopy(out, maxlen, tmp);
    }
    else
        Format(out, maxlen, "%d", GetConVarInt(cv));
}

/* Human-facing value: 0/1 becomes Off/On, floats keep 3 decimals. */
void CS2U_ParamDisplay(int idx, char[] out, int maxlen)
{
    CS2U_ParamCurrent(idx, out, maxlen);
    if (idx >= 0 && idx < g_iParamCount && g_iParamType[idx] == PARAM_TYPE_BOOL)
        strcopy(out, maxlen, StrEqual(out, "1") ? "On" : "Off");
}

/* Exact stored representation (no display rounding). Used for snapshots,
 * persistence and preset capture, where "%.3f" would silently lose precision. */
void CS2U_ParamRaw(int idx, char[] out, int maxlen)
{
    out[0] = '\0';
    if (idx < 0 || idx >= g_iParamCount)
        return;

    ConVar cv = FindConVar(g_sParamCvar[idx]);
    if (cv == null)
    {
        strcopy(out, maxlen, "MISSING");
        return;
    }
    GetConVarString(cv, out, maxlen);
}

/* True when the managed ConVar is registered in this build.  The persist layer
 * must ask this BEFORE reading a raw value: CS2U_ParamRaw answers "MISSING" for an
 * unregistered ConVar, and that sentinel is not a value -- writing it to disk (or
 * keeping it in the table) poisoned every other setting once the ConVar came back,
 * because a registered ConVar plus a "MISSING" string fails value validation. */
bool CS2U_ParamExists(int idx)
{
    if (idx < 0 || idx >= g_iParamCount)
        return false;
    return FindConVar(g_sParamCvar[idx]) != null;
}

bool CS2U_ParamCandidateIsCurrent(int idx, int cand)
{
    char candidate[CS2U_VALUE_LEN];
    strcopy(candidate, sizeof(candidate), g_sParamCand[idx][cand]);

    if (g_iParamType[idx] == PARAM_TYPE_FLOAT)
    {
        /* Compare the raw ConVar float, never its formatted text: the old
         * "%.3f" text truncated 0.055 to 0.054 and 1.6246 to 1.624, so those
         * candidates never matched and the cycle stuck on the same value. */
        ConVar cv = FindConVar(g_sParamCvar[idx]);
        if (cv == null)
            return false;
        return FloatAbs(GetConVarFloat(cv) - StringToFloat(candidate)) < 0.0006;
    }

    char current[CS2U_VALUE_LEN];
    CS2U_ParamCurrent(idx, current, sizeof(current));
    return StrEqual(current, candidate, false);
}

/* Chinese row label used by the v1.0.5 two-level menu. Falls back to the
 * English label from the parameter table when an index is unknown. */
void CS2U_ParamLabelZh(int idx, char[] out, int maxlen)
{
    if (idx < 0 || idx >= g_iParamCount)
    {
        strcopy(out, maxlen, "(unknown)");
        return;
    }

    char cvar[CS2U_CVAR_LEN];
    strcopy(cvar, sizeof(cvar), g_sParamCvar[idx]);
    if (StrEqual(cvar, "cs2feel_enable"))                       strcopy(out, maxlen, "手感总开关");
    else if (StrEqual(cvar, "cs2feel_recoil_mode"))             strcopy(out, maxlen, "后坐模式（0 原生 / 1 CS2 序列）");
    else if (StrEqual(cvar, "cs2feel_recoil_scale"))            strcopy(out, maxlen, "压枪倍率");
    else if (StrEqual(cvar, "cs2feel_recoil_view_scale"))       strcopy(out, maxlen, "相机倍率");
    else if (StrEqual(cvar, "cs2feel_ballistics_mode"))         strcopy(out, maxlen, "弹道模式（0 原生 / 1 CS2 抬升）");
    else if (StrEqual(cvar, "cs2feel_ballistics_scale"))        strcopy(out, maxlen, "弹道倍率（负值 = 分离）");
    else if (StrEqual(cvar, "cs2feel_ballistics_yaw"))          strcopy(out, maxlen, "弹道垂直摆动");
    else if (StrEqual(cvar, "cs2feel_spread_mode"))             strcopy(out, maxlen, "散布模式（0 直通 / 1 临时）");
    else if (StrEqual(cvar, "cs2feel_spread_scale"))            strcopy(out, maxlen, "散布倍率");
    else if (StrEqual(cvar, "cs2feel_spread_move"))             strcopy(out, maxlen, "散布移动项");
    else if (StrEqual(cvar, "cs2feel_spread_posture"))          strcopy(out, maxlen, "散布姿态项");
    else if (StrEqual(cvar, "cs2u_bmode"))                      strcopy(out, maxlen, "弹道策略（0 自动 / 1 单人 / 2 多人 / 3 爬升）");
    else if (StrEqual(cvar, "cs2u_movement_source"))             strcopy(out, maxlen, "移动源（0 原版 / 1 CS2 / 2 CS1.6）");
    else if (StrEqual(cvar, "cs2movement_apply_global"))        strcopy(out, maxlen, "全局 sv_* 层");
    else if (StrEqual(cvar, "cs2movement_engine_speed"))        strcopy(out, maxlen, "逐人引擎速度");
    else if (StrEqual(cvar, "cs2movement_duck_speed"))          strcopy(out, maxlen, "逐人蹲速");
    else if (StrEqual(cvar, "cs2movement_air_jump_speed"))      strcopy(out, maxlen, "CS2 空中速度（可选）");
    else if (StrEqual(cvar, "cs2movement_lowspeed_sustain"))    strcopy(out, maxlen, "低速维持（可选）");
    else if (StrEqual(cvar, "cs2movement_crouch_slide"))        strcopy(out, maxlen, "蹲下滑行（可选）");
    else if (StrEqual(cvar, "cs2movement_crouch_slide_client")) strcopy(out, maxlen, "客户端滑行（全局副作用）");
    else if (StrEqual(cvar, "cs2movement_crouch_slide_time"))   strcopy(out, maxlen, "滑行衰减时间");
    else if (StrEqual(cvar, "cs2movement_crouch_slide_min_speed")) strcopy(out, maxlen, "滑行最低启动速度");
    else if (StrEqual(cvar, "cs2movement_crouch_enable"))       strcopy(out, maxlen, "蹲下模型");
    else if (StrEqual(cvar, "cs2movement_maxspeed"))            strcopy(out, maxlen, "逐人速度上限");
    else if (StrEqual(cvar, "cs2movement_weapon_speed_mode"))   strcopy(out, maxlen, "武器速度表（1 CS2 / 0 原生）");
    else if (StrEqual(cvar, "cs2movement_duck_speed_min"))      strcopy(out, maxlen, "蹲速下限（0 关闭）");
    else if (StrEqual(cvar, "cs2movement_base_speed"))          strcopy(out, maxlen, "兜底速度（未映射武器）");
    else if (StrEqual(cvar, "cs2movement_injury_enable"))       strcopy(out, maxlen, "受伤减速");
    else if (StrEqual(cvar, "cs2movement_injury_mode"))         strcopy(out, maxlen, "受伤模式（1 比例 / 0 绝对值）");
    else if (StrEqual(cvar, "cs2movement_injury_health"))       strcopy(out, maxlen, "踉跄血量阈值（0 引擎）");
    else if (StrEqual(cvar, "cs2movement_injury_speed"))        strcopy(out, maxlen, "受伤速度（u/s；0 引擎）");
    else if (StrEqual(cvar, "cs2movement_injury_base"))         strcopy(out, maxlen, "健康基准速度（比例）");
    else if (StrEqual(cvar, "cs2movement_injury_temp_health"))  strcopy(out, maxlen, "计入临时生命");
    else if (StrEqual(cvar, "cs2movement_injury_adrenaline"))   strcopy(out, maxlen, "肾上腺素豁免");
    else if (StrEqual(cvar, "cs2movement_water_enable"))        strcopy(out, maxlen, "水面减速");
    else if (StrEqual(cvar, "cs2movement_water_slowdown"))      strcopy(out, maxlen, "水面减速强度（眼深）");
    else if (StrEqual(cvar, "cs2u_tracer_enable"))              strcopy(out, maxlen, "曳光 / 弹道光束");
    else if (StrEqual(cvar, "cs2u_tracer_width"))               strcopy(out, maxlen, "曳光宽度");
    else if (StrEqual(cvar, "cs2u_tracer_life"))                strcopy(out, maxlen, "曳光存活时间");
    else if (StrEqual(cvar, "cs16movement_duck_pop"))            strcopy(out, maxlen, "小跳（0 关 / 1 开）");
    else if (StrEqual(cvar, "cs16movement_duck_pop_mode"))       strcopy(out, maxlen, "小跳抬升档位（0 位移 18u / 1 速度 37u / 2 CS1.6 链式 18u）");
    else if (StrEqual(cvar, "cs16movement_jump_buffer"))         strcopy(out, maxlen, "连跳衔接宽限（0 严格 / 8 宽松，空中按跳落地兑现）");
    else if (StrEqual(cvar, "cs16movement_accelerate"))          strcopy(out, maxlen, "地面加速（P1）");
    else if (StrEqual(cvar, "cs16movement_airaccelerate"))       strcopy(out, maxlen, "空中加速（P2）");
    else if (StrEqual(cvar, "cs16movement_aircap"))              strcopy(out, maxlen, "空速帽（P3）");
    else if (StrEqual(cvar, "cs16movement_friction"))            strcopy(out, maxlen, "地面摩擦（P4）");
    else if (StrEqual(cvar, "cs16movement_stopspeed"))           strcopy(out, maxlen, "停止速度（P5）");
    else if (StrEqual(cvar, "cs16movement_maxvelocity"))         strcopy(out, maxlen, "速度上限（P9）");
    else if (StrEqual(cvar, "cs16movement_jumpspeed"))           strcopy(out, maxlen, "跳跃初速（P13）");
    else if (StrEqual(cvar, "cs16movement_duckmult"))            strcopy(out, maxlen, "蹲速系数（P15）");
    else if (StrEqual(cvar, "cs16movement_weapons_enable"))      strcopy(out, maxlen, "武器速度表（P12）");
    else if (StrEqual(cvar, "cs16movement_edgefriction"))       strcopy(out, maxlen, "边缘摩擦倍率（P6，边缘触发为近似）");
    /* 1.0.47 (docs\65): the local-assists switches.  The Chinese half says what the
     * switch DOES to a player, because "duck_slide" alone reads like the cs2 crouch
     * slide that docs\61 P2 proved wrong for this purpose. */
    /* docs\71: the four assist switches, personal first then server-wide.  The
     * 括号里那两个字就是这一页的全部契约（个人 / 全服），别省：两个同名功能只靠它区分。 */
    else if (StrEqual(cvar, "cs16movement_bhop_hold"))           strcopy(out, maxlen, "按住跳跃连跳（个人）");
    else if (StrEqual(cvar, "cs16movement_duck_pop_hold"))       strcopy(out, maxlen, "按住蹲键小跳（个人）");
    else if (StrEqual(cvar, "cs16movement_bhop_auto"))           strcopy(out, maxlen, "按住跳跃连跳（全服）");
    else if (StrEqual(cvar, "cs16movement_duck_pop_auto"))       strcopy(out, maxlen, "按住蹲键小跳（全服）");
    else if (StrEqual(cvar, "cs16movement_duck_slide"))          strcopy(out, maxlen, "半蹲松键抬升（CJ 计数）");
    else if (StrEqual(cvar, "cs16movement_duck_air"))            strcopy(out, maxlen, "空中按蹲才算数");
    else if (StrEqual(cvar, "cs16movement_air_duck"))            strcopy(out, maxlen, "空中蹲速");
    else                                                        strcopy(out, maxlen, g_sParamLabel[idx]);
}

/* Display value with Chinese bools (开/关). */
void CS2U_ParamValueZh(int idx, char[] out, int maxlen)
{
    CS2U_ParamDisplay(idx, out, maxlen);
    if (idx >= 0 && idx < g_iParamCount && g_iParamType[idx] == PARAM_TYPE_BOOL)
        strcopy(out, maxlen, StrEqual(out, "On") ? "开" : "关");
}
