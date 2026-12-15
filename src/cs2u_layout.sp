/**
 * cs2u_layout.sp -- menu.cfg loader, validation and built-in default layout.
 *
 * The menu is still defined in code (stable item keys); the config only owns
 * grouping order, basic-view visibility, page permissions, telemetry and the
 * auth lists. That keeps every key statically checkable and lets a bad file
 * fall back to the built-in layout without leaving a half-rendered menu.
 *
 * File: addons/sourcemod/configs/cs2unified/menu.cfg
 *
 *   "CS2UnifiedMenu"
 *   {
 *       "schema" "2"
 *       "menu"
 *       {
 *           "advanced_default" "0"
 *           "default_preset" "cs2_full"
 *           "order.local"   "act:bhop_bind,act:cj_auto,cvar:cs16movement_bhop_hold,..."
 *           "order.feel"    "act:recoil,act:bmode,cvar:cs2feel_enable,..."
 *           "order.move"    "cvar:cs16movement_duck_pop,cvar:cs16movement_duck_pop_mode,act:slide_tier,..."
 *           "order.visual"  "cvar:cs2u_tracer_enable,...,act:client_detect"
 *           "order.status"  "act:status_full,act:status_plain,act:auth_log,..."
 *           "order.config"  "act:save,act:save_custom,act:reload,act:rollback,act:path,act:menu_reset"
 *           "visible.basic" "feel,move,local,visual,status"
 *           "perm.config" "root"
 *           "perm.diy"    "root"
 *           "perm.diag"   "root"
 *           "confirm_destructive" "0"
 *           "telemetry" "1"
 *       }
 *       "auth"
 *       {
 *           "priority" "steamid"
 *           "steamids" { "0" "STEAM_1:0:xxxxxx root" }
 *           "groups"   { "0" "Full Admins root" }
 *       }
 *   }
 *
 * Fail-closed: parse error, unknown/duplicate item key, empty order list,
 * priority != steamid, or more than 20 configurable keys rejects the whole
 * layout and restores the built-in default (MENU-CONFIG-FALLBACK); the auth
 * lists are cleared too, so a bad file falls back to SourceMod flags instead
 * of locking every admin out.
 */

#if defined _cs2u_layout_included
 #endinput
#endif
#define _cs2u_layout_included

#define CS2U_MENU_CFG_ABSENT "\x01"
#define CS2U_MENU_CFG_MAX_KEYS 20

void CS2U_MenuCfgPath(char[] path, int maxlen)
{
    BuildPath(Path_SM, path, maxlen, "configs/cs2unified/menu.cfg");
}

void CS2U_CtxName(int ctx, char[] out, int maxlen)
{
    switch (ctx)
    {
        case CS2U_CTX_LOCAL:   strcopy(out, maxlen, "local");
        case CS2U_CTX_FEEL:    strcopy(out, maxlen, "feel");
        case CS2U_CTX_MOVE:    strcopy(out, maxlen, "move");
        case CS2U_CTX_VISUAL:  strcopy(out, maxlen, "visual");
        case CS2U_CTX_STATUS:  strcopy(out, maxlen, "status");
        case CS2U_CTX_CONFIG:  strcopy(out, maxlen, "config");
        default:               strcopy(out, maxlen, "root");
    }
}

bool CS2U_OrderHas(int ctx, const char[] key)
{
    for (int i = 0; i < g_iOrderCount[ctx]; i++)
        if (StrEqual(g_sOrder[ctx][i], key, false))
            return true;
    return false;
}

/* A key that belongs to a DIFFERENT page than the one listing it, where the move
 * is a known one (an action whose CS2U_ActionCtx names another page).
 *
 * The distinction matters: "unknown item" means the file is wrong and the whole
 * layout must be rejected (fail-closed).  "Known item, wrong page" means the file
 * was written by an older version and is fine except for the skew -- rejecting it
 * would silently revert every custom order on upgrade, which is worse than the
 * skew.  Measured on the bed 2026-12-11: without this the very file the migration
 * was written for was rejected before the migration could run.
 *
 * Deliberately narrow: the act must EXIST (CS2U_ActionCtx != -1) and belong
 * somewhere else.  A typo still rejects the file. */
bool CS2U_OrderKeyRelocated(int ctx, const char[] key)
{
    if (StrContains(key, "act:", false) != 0)
        return false;
    int owner = CS2U_ActionCtx(key[4]);
    return owner != -1 && owner != ctx;
}

/* 1.0.45 (docs\56 phase 2b-2): keys whose SUBJECT was deleted.  They are not
 * "unknown" -- they were valid in 1.0.44 and every upgraded server's menu.cfg
 * still carries them.  Rejecting them (the default for an unknown item) threw the
 * WHOLE layout away on the bed: `MENU-CONFIG-FALLBACK reason=order.presets:
 * unknown item 'preset:cs2_full'` -- and with it the operator's order, perms and
 * auth list.  A retired key is dropped with a log line instead; the page that used
 * to own it either builds its own rows (the vanilla page) or no longer exists. */
bool CS2U_OrderKeyRetired(const char[] key)
{
    /* The preset container and the DIY slots it served. */
    if (StrContains(key, "preset:", false) == 0)
        return true;
    /* "save the current values as a DIY preset" -- nothing to save it into. */
    if (StrEqual(key, "act:save_custom", false))
        return true;
    /* 1.0.47 (docs\65 section 3.2): the vanilla page's confirm row.  Slot 1 is now
     * the local-assists page; the row it used to own has no subject left, and an
     * upgraded menu.cfg that ordered it must lose the row, not the whole layout. */
    if (StrEqual(key, "act:usevanilla", false))
        return true;
    /* 1.0.46 (docs\65 section 7): the two movement master switches stopped being
     * managed parameters -- the movement source is their only writer now -- so both
     * cvar keys became "unknown item".  Unknown means "reject the whole layout", and
     * EVERY deployed menu.cfg still lists them (order.move and order.cs16).  Drop
     * the two rows with a line in the log instead: an upgraded server loses two rows
     * it can no longer use, not its order / perms / auth list. */
    if (StrEqual(key, "cvar:cs2movement_enable", false)
     || StrEqual(key, "cvar:cs16movement_enable", false)
     || StrEqual(key, "cvar:cs16movement_default_model", false))
        return true;
    /* 1.0.51 (docs\69): the visual page's four Left4Neko rows and the status page's
     * Left4Neko probe are gone -- the client half is a stock decal switch now.
     * Every deployed menu.cfg still lists these five, and "unknown item" means
     * "reject the whole layout"; drop the rows with one log line and let
     * CS2U_OrderAppendMissing() put the new client_* rows back. */
    if (StrEqual(key, "act:camera_detect", false)
     || StrEqual(key, "act:camera_zero", false)
     || StrEqual(key, "act:camera_off", false)
     || StrEqual(key, "act:camera_note", false)
     || StrEqual(key, "act:diag_l4n", false))
        return true;
    /* player-release trim: the movement self-test row is gone (a player build has
     * no static self-test surface), so act:diag_move is no longer a known item.
     * Every deployed menu.cfg still lists it, and "unknown item" means "reject the
     * whole layout"; drop just that row. */
    if (StrEqual(key, "act:diag_move", false))
        return true;
    /* 1.0.74 (player-release): the cs1.6 model page is gone from the menu.  Every
     * deployed menu.cfg still lists its rows (act:model / act:cs16_weapons and the
     * model knobs), and "unknown item" means "reject the whole layout".  Drop each
     * retired row with one MENU-CFG-MIGRATE line instead; the duck-pop knobs are
     * NOT listed here -- they moved to the cs2 page and are still valid keys. */
    if (StrEqual(key, "act:model", false) || StrEqual(key, "act:cs16_weapons", false))
        return true;
    if (StrEqual(key, "cvar:cs16movement_engine_cap", false)
     || StrEqual(key, "cvar:cs16movement_jump_buffer", false)
     || StrEqual(key, "cvar:cs16movement_accelerate", false)
     || StrEqual(key, "cvar:cs16movement_airaccelerate", false)
     || StrEqual(key, "cvar:cs16movement_aircap", false)
     || StrEqual(key, "cvar:cs16movement_friction", false)
     || StrEqual(key, "cvar:cs16movement_stopspeed", false)
     || StrEqual(key, "cvar:cs16movement_maxvelocity", false)
     || StrEqual(key, "cvar:cs16movement_jumpspeed", false)
     || StrEqual(key, "cvar:cs16movement_duckmult", false)
     || StrEqual(key, "cvar:cs16movement_weapons_enable", false)
     || StrEqual(key, "cvar:cs16movement_edgefriction", false)
     || StrEqual(key, "cvar:cs16movement_duck_slide", false)
     || StrEqual(key, "cvar:cs16movement_duck_air", false)
     || StrEqual(key, "cvar:cs16movement_air_duck", false))
        return true;
    return false;
}

/* 1.0.50a (docs\65 §十.3): "the entry must sit under its switch" has to hold for an
 * UPGRADED server too, and those already carry act:weapon_speeds --
 * from 1.0.11 it was appended at the END of the page, so "insert when missing" never
 * fires and the row stays where it was.  This MOVES an existing key under its anchor
 * instead, and says so once.  Without it the placement only worked on a fresh install. */
void CS2U_OrderEnsureAfter(int ctx, const char[] afterKey, const char[] key)
{
    int at = -1, cur = -1;
    for (int i = 0; i < g_iOrderCount[ctx]; i++)
    {
        if (StrEqual(g_sOrder[ctx][i], afterKey, false))
            at = i;
        if (StrEqual(g_sOrder[ctx][i], key, false))
            cur = i;
    }

    if (at < 0)
    {
        /* The switch itself is not in the stored order (operator removed it): the entry
         * must still be reachable, so keep it wherever it is, or append it. */
        if (cur < 0)
            CS2U_OrderPush(ctx, key);
        return;
    }
    if (cur == at + 1)
        return;                     /* already directly under the switch */

    if (cur >= 0)
    {
        for (int i = cur; i + 1 < g_iOrderCount[ctx]; i++)
            strcopy(g_sOrder[ctx][i], CS2U_ITEM_KEY_LEN, g_sOrder[ctx][i + 1]);
        g_iOrderCount[ctx]--;

        at = -1;
        for (int i = 0; i < g_iOrderCount[ctx]; i++)
            if (StrEqual(g_sOrder[ctx][i], afterKey, false)) { at = i; break; }
        if (at < 0)
        {
            CS2U_OrderPush(ctx, key);
            return;
        }
    }

    CS2U_Log("MENU-CFG-MIGRATE ctx=%d: '%s' relocated under '%s'", ctx, key, afterKey);
    CS2U_OrderInsertAfter(ctx, afterKey, key);
}

/* 1.0.50a (docs\65 §十.3): the owner wants the weapon-table ENTRY to sit right under
 * the switch that enables the table ("put it below 'is the speed table on'"), not at
 * the bottom of the page where 1.0.11 parked it.  Appending would put it at the end
 * again, so this inserts AFTER a named key and shifts the rest.  A missing anchor
 * falls back to a plain append: an upgraded menu.cfg that dropped the switch must
 * still get the entry somewhere rather than not at all. */
void CS2U_OrderInsertAfter(int ctx, const char[] afterKey, const char[] key)
{
    int at = -1;
    for (int i = 0; i < g_iOrderCount[ctx]; i++)
    {
        if (StrEqual(g_sOrder[ctx][i], afterKey, false))
        {
            at = i;
            break;
        }
    }
    if (at < 0 || g_iOrderCount[ctx] >= CS2U_MAX_ORDER)
    {
        CS2U_OrderPush(ctx, key);
        return;
    }
    for (int i = g_iOrderCount[ctx]; i > at + 1; i--)
        strcopy(g_sOrder[ctx][i], CS2U_ITEM_KEY_LEN, g_sOrder[ctx][i - 1]);
    strcopy(g_sOrder[ctx][at + 1], CS2U_ITEM_KEY_LEN, key);
    g_iOrderCount[ctx]++;
}

bool CS2U_OrderPush(int ctx, const char[] key)
{
    /* A silent drop here is exactly how a row once disappeared (docs\38 §8): the
     * stored keys plus appended managed parameters hit the old cap of 40, and the
     * next push returned false with nobody looking.  Capacity is now 64 (g_sOrder
     * is 7x64x48 = 21.5 KB) and an overflow is loud, so the next time a parameter
     * group grows the operator sees MENU-ORDER-FULL instead of a missing row. */
    if (g_iOrderCount[ctx] >= CS2U_MAX_ORDER)
    {
        CS2U_Log("MENU-ORDER-FULL ctx=%d key=%s (raised CS2U_MAX_ORDER?)", ctx, key);
        return false;
    }
    strcopy(g_sOrder[ctx][g_iOrderCount[ctx]], CS2U_ITEM_KEY_LEN, key);
    g_iOrderCount[ctx]++;
    return true;
}

void CS2U_PushCvar(int ctx, const char[] cvar)
{
    char key[CS2U_ITEM_KEY_LEN];
    Format(key, sizeof(key), "cvar:%s", cvar);
    CS2U_OrderPush(ctx, key);
}

void CS2U_PushAct(int ctx, const char[] id)
{
    char key[CS2U_ITEM_KEY_LEN];
    Format(key, sizeof(key), "act:%s", id);
    CS2U_OrderPush(ctx, key);
}

/* Which page owns an action id; also the allow-list for "act:" keys. */
int CS2U_ActionCtx(const char[] id)
{
    /* 1.0.51 (docs\69 §3.5): the camera/ballistics ratio knob lives next to the
     * recoil structure row -- they write the same seven cvars, so they belong on
     * the same page and must not be separated by a page break. */
    if (StrEqual(id, "recoil") || StrEqual(id, "camratio")
     || StrEqual(id, "bmode")
     || StrEqual(id, "clientinfo") || StrEqual(id, "facts"))
        return CS2U_CTX_FEEL;
    if (StrEqual(id, "slide_tier"))
        return CS2U_CTX_MOVE;
    /* 1.0.74 (player-release): the cs1.6 model page and its weapon-table page are
     * gone from the menu (act:model / act:cs16_weapons are retired keys now). */
    if (StrEqual(id, "weapon_speeds"))
        return CS2U_CTX_MOVE;
    /* 1.0.12: the tick-environment page hangs off movement.  It is code-owned
     * like weapon_speeds (no CS2U_CTX_* of its own: the context list is what
     * menu.cfg is allowed to order, and this page has no order). */
    if (StrEqual(id, "env_adapt"))
        return CS2U_CTX_MOVE;
    /* 1.0.51 (docs\69): the visual page's client block changed owner.  It used to
     * guide a Left4Neko cvar (camera_*); it now guides the stock decal switch
     * (client_*).  The old ids are retired in CS2U_OrderKeyRetired(), so an
     * upgraded menu.cfg loses four rows and gets the new ones appended. */
    if (StrEqual(id, "client_detect") || StrEqual(id, "client_strict")
     || StrEqual(id, "client_restore") || StrEqual(id, "client_note")
     || StrEqual(id, "client_patch"))
        return CS2U_CTX_VISUAL;
    if (StrEqual(id, "status_full") || StrEqual(id, "status_plain")
     || StrEqual(id, "auth_log")
     || StrEqual(id, "diag_verify")
     || StrEqual(id, "diag_gamedata") || StrEqual(id, "diag_client"))
        return CS2U_CTX_STATUS;
    if (StrEqual(id, "save")
     || StrEqual(id, "reload") || StrEqual(id, "rollback")
     || StrEqual(id, "path") || StrEqual(id, "menu_reset"))
        return CS2U_CTX_CONFIG;
    /* 1.0.47 (docs\65 section 3.3, class A): the two client-side rows of the
     * local-assists page.  They ECHO a command -- the server cannot press a key for
     * anyone (docs\65: no origin lift, no vz write, the jump detour needs the
     * player's own IN_JUMP), so an act row here is a text panel, not an actuator.
     *
     * docs\71: the four assists are ordinary managed parameters, NOT acts -- one
     * switch per row, one value per switch, so the page needs no renderer for them. */
    if (StrEqual(id, "bhop_bind") || StrEqual(id, "cj_auto"))
        return CS2U_CTX_LOCAL;
    return -1;
}

bool CS2U_ItemKnown(int ctx, const char[] key)
{
    if (StrContains(key, "cvar:", false) == 0)
        return CS2U_ParamFind(key[5]) >= 0;
    /* 1.0.45: "preset:" keys are no longer a known item type.  A stored order
     * written by 1.0.45 still carries seven of them; they are dropped at load
     * (MENU-CFG-SKIP) instead of rendering as rows that do nothing. */
    if (StrContains(key, "act:", false) == 0)
        return CS2U_ActionCtx(key[4]) == ctx;
    return false;
}

/* Built-in layout. Preset order follows the 2026-10/11 ACTION-log ranking;
 * slide first inside movement; tracer first inside visual. */
void CS2U_MenuCfgDefaults()
{
    for (int c = 0; c < CS2U_CTX_COUNT; c++)
    {
        g_iOrderCount[c] = 0;
        g_bBasicVisible[c] = false;
    }
    g_bBasicVisible[CS2U_CTX_LOCAL] = true;
    g_bBasicVisible[CS2U_CTX_FEEL] = true;
    g_bBasicVisible[CS2U_CTX_MOVE] = true;
    /* 1.0.74 (player-release): the cs1.6 model page is gone; the basic view is
     * feel, move, local, visual, status + advanced toggle. */
    g_bBasicVisible[CS2U_CTX_VISUAL] = true;
    g_bBasicVisible[CS2U_CTX_STATUS] = true;
    g_bBasicVisible[CS2U_CTX_CONFIG] = false;

    g_bMenuAdvancedDefault = false;
    g_bMenuTelemetry = true;
    g_bMenuConfirmDestructive = false;
    g_bPermConfig = true;
    g_bPermDiag = true;

    /* 1.0.47 (docs\65 section 3.3): slot 1 is the local-assists page and it DOES
     * own rows now -- the vanilla page before it built its three rows inline and
     * stored none.  Client rows first: they only echo a command, then the three
     * server-side switches, all default 0.  The order of these two blocks is the
     * page's two group headers. */
    /* docs\71: the two echo rows live in the personal group (they change nothing on
     * the server), so they are pushed before the parameters -- CS2U_KeyGroup files
     * both of them under group 0, and CS2U_AddOrderRows emits a header per group. */
    CS2U_PushAct(CS2U_CTX_LOCAL, "bhop_bind");
    CS2U_PushAct(CS2U_CTX_LOCAL, "cj_auto");
    /* The four assist switches are plain managed parameters in registration order:
     * the two *_hold (personal) were registered first, the two *_auto second, so the
     * page's two groups come out in the right order without a special case here. */
    for (int i = 0; i < g_iParamCount; i++)
        if (g_iParamGroup[i] == PARAM_GROUP_LOCAL)
            CS2U_PushCvar(CS2U_CTX_LOCAL, g_sParamCvar[i]);

    /* feel: the profile row first, then the low-level policy row (cs2u_bmode,
     * same Structure group), the two read-only explainers, then the raw knobs.
     * cs2u_bmode is managed and persisted; listing it explicitly keeps the built-in
     * default, the fallback and the shipped menu.cfg identical (2026-12-15, docs\87). */
    CS2U_PushAct(CS2U_CTX_FEEL, "camratio");
    CS2U_PushCvar(CS2U_CTX_FEEL, "cs2u_bmode");
    CS2U_PushAct(CS2U_CTX_FEEL, "clientinfo");
    CS2U_PushAct(CS2U_CTX_FEEL, "facts");
    for (int i = 0; i < g_iParamCount; i++)
    {
        if (g_iParamGroup[i] != PARAM_GROUP_FEEL)
            continue;
        if (StrEqual(g_sParamCvar[i], "cs2u_bmode", false))
            continue;   /* pushed explicitly above */
        CS2U_PushCvar(CS2U_CTX_FEEL, g_sParamCvar[i]);
    }

    /* move (1.0.74 player-release): the duck-pop section comes FIRST on the cs2
     * movement page, so the small-jump switch is the first thing an admin sees
     * after opening 移动 · cs2 模型.  Then slide (highest measured frequency),
     * injury, water, speed. */
    for (int i = 0; i < g_iParamCount; i++)
        if (g_iParamGroup[i] == PARAM_GROUP_POP)
            CS2U_PushCvar(CS2U_CTX_MOVE, g_sParamCvar[i]);
    CS2U_PushAct(CS2U_CTX_MOVE, "slide_tier");
    CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_crouch_slide");
    CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_crouch_slide_time");
    CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_crouch_slide_min_speed");
    CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_crouch_slide_client");
    for (int i = 0; i < g_iParamCount; i++)
        if (g_iParamGroup[i] == PARAM_GROUP_INJURY)
            CS2U_PushCvar(CS2U_CTX_MOVE, g_sParamCvar[i]);
    for (int i = 0; i < g_iParamCount; i++)
        if (g_iParamGroup[i] == PARAM_GROUP_WATER)
            CS2U_PushCvar(CS2U_CTX_MOVE, g_sParamCvar[i]);
    for (int i = 0; i < g_iParamCount; i++)
    {
        if (g_iParamGroup[i] != PARAM_GROUP_MOVE)
            continue;
        if (StrEqual(g_sParamCvar[i], "cs2movement_crouch_slide", false)
         || StrEqual(g_sParamCvar[i], "cs2movement_crouch_slide_client", false)
         || StrEqual(g_sParamCvar[i], "cs2movement_crouch_slide_time", false)
         || StrEqual(g_sParamCvar[i], "cs2movement_crouch_slide_min_speed", false)
         || StrEqual(g_sParamCvar[i], "cs2movement_weapon_speed_mode", false)
         || StrEqual(g_sParamCvar[i], "cs2u_movement_source", false))
            continue;
        CS2U_PushCvar(CS2U_CTX_MOVE, g_sParamCvar[i]);
    }
    /* 1.0.50a: the weapon table's switch and its entry stay together, after the
     * speed/model block so the "速度与模型" header is not broken in two. */
    CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_weapon_speed_mode");
    CS2U_PushAct(CS2U_CTX_MOVE, "weapon_speeds");

    /* 1.0.12: environment adaptation.  After the table: it is a "set up once
     * per server" action, not part of a round's tuning. */
    CS2U_PushAct(CS2U_CTX_MOVE, "env_adapt");

    /* visual: tracer parameters, then the client-side camera guide rows. */
    for (int i = 0; i < g_iParamCount; i++)
        if (g_iParamGroup[i] == PARAM_GROUP_VISUAL)
            CS2U_PushCvar(CS2U_CTX_VISUAL, g_sParamCvar[i]);
    CS2U_PushAct(CS2U_CTX_VISUAL, "client_detect");
    CS2U_PushAct(CS2U_CTX_VISUAL, "client_patch");
    CS2U_PushAct(CS2U_CTX_VISUAL, "client_strict");
    CS2U_PushAct(CS2U_CTX_VISUAL, "client_restore");
    CS2U_PushAct(CS2U_CTX_VISUAL, "client_note");

    /* status / diagnostics. */
    CS2U_PushAct(CS2U_CTX_STATUS, "status_full");
    CS2U_PushAct(CS2U_CTX_STATUS, "status_plain");
    CS2U_PushAct(CS2U_CTX_STATUS, "auth_log");
    CS2U_PushAct(CS2U_CTX_STATUS, "diag_verify");
    CS2U_PushAct(CS2U_CTX_STATUS, "diag_gamedata");
    CS2U_PushAct(CS2U_CTX_STATUS, "diag_client");

    /* config page. */
    CS2U_PushAct(CS2U_CTX_CONFIG, "save");
    CS2U_PushAct(CS2U_CTX_CONFIG, "reload");
    CS2U_PushAct(CS2U_CTX_CONFIG, "rollback");
    CS2U_PushAct(CS2U_CTX_CONFIG, "path");
    CS2U_PushAct(CS2U_CTX_CONFIG, "menu_reset");
}

/* A menu.cfg written before a managed parameter existed must not hide that
 * parameter.  deploy.ps1 installs menu.cfg with onlyIfMissing, so an upgraded
 * server keeps its old file -- and would then render no row for the new water
 * pair while the cvar itself works and is settable from sm_cs2u_set.  Append
 * (never reorder, never duplicate) every managed parameter that belongs to a
 * context but has no key in the stored order. */
void CS2U_OrderAppendMissing(int ctx)
{
    bool feelCtx   = (ctx == CS2U_CTX_FEEL);
    bool moveCtx   = (ctx == CS2U_CTX_MOVE);
    bool visualCtx = (ctx == CS2U_CTX_VISUAL);
    /* 1.0.47 (docs\65 section 3.2): slot 1 owns its switches now, so it is a
     * normal context here instead of the early return the empty vanilla page used.
     * An upgraded menu.cfg has no order.local at all (its slot-1 key was
     * order.presets), so the built-in default -- acts + switches -- is what renders. */
    bool localCtx  = (ctx == CS2U_CTX_LOCAL);
    if (!feelCtx && !moveCtx && !visualCtx && !localCtx)
        return;

    /* cs2u_bmode is represented by act:bmode when that row is present. */
    bool bmodeIsAction = feelCtx && CS2U_OrderHas(ctx, "act:bmode");

    for (int i = 0; i < g_iParamCount; i++)
    {
        int group = g_iParamGroup[i];
        bool belongs;
        if (feelCtx)        belongs = (group == PARAM_GROUP_FEEL);
        else if (visualCtx) belongs = (group == PARAM_GROUP_VISUAL);
        else if (localCtx)  belongs = (group == PARAM_GROUP_LOCAL);
        else                belongs = (group == PARAM_GROUP_MOVE
                                    || group == PARAM_GROUP_INJURY
                                    || group == PARAM_GROUP_WATER
                                    || group == PARAM_GROUP_POP);
        if (!belongs)
            continue;
        if (bmodeIsAction && StrEqual(g_sParamCvar[i], "cs2u_bmode", false))
            continue;
        /* The movement source is the root page's first row (act:movementsource);
         * appending a second cvar row to move was a duplicate (2026-12-15, docs\87). */
        if (moveCtx && StrEqual(g_sParamCvar[i], "cs2u_movement_source", false))
            continue;

        char key[CS2U_ITEM_KEY_LEN];
        Format(key, sizeof(key), "cvar:%s", g_sParamCvar[i]);
        if (!CS2U_OrderHas(ctx, key))
            CS2U_OrderPush(ctx, key);
    }

    /* 2026-12-15 (docs\87): keep every group contiguous on upgraded menu.cfg files.
     * The slide decay row belongs to the Slide group; the weapon-table pair sits
     * after the speed/model block.  EnsureAfter moves existing keys (logged once). */
    if (moveCtx)
    {
        CS2U_OrderEnsureAfter(ctx, "cvar:cs2movement_crouch_slide_min_speed", "cvar:cs2movement_crouch_slide_time");
        CS2U_OrderEnsureAfter(ctx, "cvar:cs2movement_base_speed", "cvar:cs2movement_weapon_speed_mode");
    }

    /* Code-owned feature entry (1.0.11).  A menu.cfg written before the
     * weapon-speed page existed has no act:weapon_speeds, and without this the
     * table would be unreachable from the menu on every upgraded server. */
    if (moveCtx)
        CS2U_OrderEnsureAfter(ctx, "cvar:cs2movement_weapon_speed_mode", "act:weapon_speeds");

    if (moveCtx)
        CS2U_OrderEnsureAfter(ctx, "act:weapon_speeds", "act:env_adapt");

    /* 2026-12-15: old feel configs get the policy row right after the profile row. */
    if (feelCtx && !bmodeIsAction)
        CS2U_OrderEnsureAfter(ctx, "act:camratio", "cvar:cs2u_bmode");

    /* Same trap, second time (1.0.12): an upgraded server keeps its old
     * menu.cfg, so the environment page needs the same fallback or it is
     * permanently hidden while sm_cs2u_env works fine. */
    if (moveCtx && !CS2U_OrderHas(ctx, "act:env_adapt"))
        CS2U_OrderPush(ctx, "act:env_adapt");

    /* 1.0.74 (player-release): an upgraded menu.cfg was written while the duck-pop
     * knobs lived on the removed cs1.6 page, so its order.move has no key for
     * them.  The group filter above appends PARAM_GROUP_POP to the cs2 movement
     * page; this only makes sure they land while the rest of the old layout keeps
     * its order.  (No cs1.6-page keys are appended any more: its shared cs2 layers
     * already have rows on the movement page.) */
}

void CS2U_MenuCfgFallback(const char[] reason)
{
    CS2U_MenuCfgDefaults();
    strcopy(g_sMenuCfgError, sizeof(g_sMenuCfgError), reason);
    g_bMenuCfgLoaded = true;
    g_bMenuTelemetry = false;
    CS2U_Log("MENU-CONFIG-FALLBACK reason=%s", reason);

    /* 2026-12-10: a cosmetic layout problem must never downgrade the permission
     * model.  This used to call CS2U_AuthClear() -- so a menu.cfg that failed to
     * parse (a UTF-8 BOM was enough) left the strict SteamID/group table empty and
     * every ADMIN-flagged client silently fell back to the SourceMod flag path.
     * The table is now only cleared at the COMMIT point in CS2U_MenuCfgLoad, i.e.
     * once the file has passed every check; a rejection here keeps whatever was
     * loaded before. */
    if (g_iAuthSteamCount > 0 || g_iAuthGroupCount > 0)
        CS2U_Log("MENU-CONFIG-FALLBACK-KEEP-AUTH steamids=%d groups=%d strict=%d",
                 g_iAuthSteamCount, g_iAuthGroupCount, g_bAuthStrict ? 1 : 0);
}

bool CS2U_MenuCfgParseOrder(int ctx, const char[] keyName, const char[] raw,
                            char[] err, int errLen)
{
    char ctxName[16];
    CS2U_CtxName(ctx, ctxName, sizeof(ctxName));

    char parts[CS2U_MAX_ORDER][CS2U_ITEM_KEY_LEN];
    int n = ExplodeString(raw, ",", parts, CS2U_MAX_ORDER, CS2U_ITEM_KEY_LEN);
    /* An EMPTY order is legal.  1.0.45 relied on it for slot 1 (the vanilla page
     * stored nothing); 1.0.47 gives slot 1 rows again, so the shipped file carries
     * them -- but an operator who empties order.local on purpose must get a page
     * with no order rows rather than a rejected layout. */
    if (n <= 0)
    {
        g_iOrderCount[ctx] = 0;
        return true;
    }
    if (n >= CS2U_MAX_ORDER)
    {
        Format(err, errLen, "%s has too many items (>=%d)", keyName, CS2U_MAX_ORDER);
        return false;
    }

    char tmp[CS2U_MAX_ORDER][CS2U_ITEM_KEY_LEN];
    int tn = 0;
    for (int i = 0; i < n; i++)
    {
        TrimString(parts[i]);
        if (parts[i][0] == '\0')
            continue;
        if (!CS2U_ItemKnown(ctx, parts[i]))
        {
            /* A known-but-moved key is dropped here (a managed parameter comes
             * back via CS2U_OrderAppendMissing); reject only what is genuinely
             * unknown.  See CS2U_OrderKeyRelocated. */
            if (CS2U_OrderKeyRelocated(ctx, parts[i]))
            {
                CS2U_Log("MENU-CFG-MIGRATE %s: item '%s' belongs to another page, moved",
                         keyName, parts[i]);
                continue;
            }
            if (CS2U_OrderKeyRetired(parts[i]))
            {
                CS2U_Log("MENU-CFG-MIGRATE %s: item '%s' retired (no subject left in %s)",
                         keyName, parts[i], CS2U_VERSION);
                continue;
            }
            Format(err, errLen, "%s: unknown item '%s'", keyName, parts[i]);
            return false;
        }
        for (int j = 0; j < tn; j++)
        {
            if (StrEqual(tmp[j], parts[i], false))
            {
                Format(err, errLen, "%s: duplicate item '%s'", keyName, parts[i]);
                return false;
            }
        }
        strcopy(tmp[tn], CS2U_ITEM_KEY_LEN, parts[i]);
        tn++;
    }
    /* Empty after dropping retired/blank items is legal for the same reason an
     * empty raw value is -- see the note at the top of this function. */
    if (tn == 0)
    {
        g_iOrderCount[ctx] = 0;
        return true;
    }

    g_iOrderCount[ctx] = tn;
    for (int i = 0; i < tn; i++)
        strcopy(g_sOrder[ctx][i], CS2U_ITEM_KEY_LEN, tmp[i]);
    return true;
}

int CS2U_KvCount(KeyValues kv)
{
    int n = 0;
    if (kv.GotoFirstSubKey(false))
    {
        do
        {
            n++;
        }
        while (kv.GotoNextKey(false));
        kv.GoBack();
    }
    return n;
}

void CS2U_Trim(char[] s)
{
    TrimString(s);
}

/* Entry value is "<identity> <tier>" with the tier as the LAST token, so a
 * group name may contain spaces ("Full Admins root"). */
bool CS2U_ParseAuthEntry(const char[] value, bool isGroup, const char[] keyName)
{
    char work[128];
    strcopy(work, sizeof(work), value);
    CS2U_Trim(work);
    if (work[0] == '\0')
    {
        CS2U_Log("MENU-CONFIG-AUTH-SKIP %s empty", keyName);
        return false;
    }

    int len = strlen(work);
    int sp = -1;
    for (int i = len - 1; i >= 0; i--)
    {
        if (work[i] == ' ')
        {
            sp = i;
            break;
        }
    }
    if (sp <= 0 || sp >= len - 1)
    {
        CS2U_Log("MENU-CONFIG-AUTH-SKIP %s='%s' (need '<identity> <tier>')", keyName, value);
        return false;
    }

    char identity[96];
    strcopy(identity, sizeof(identity), work);
    identity[sp] = '\0';
    CS2U_Trim(identity);

    char tierStr[16];
    int t = 0;
    for (int i = sp + 1; i < len && t < sizeof(tierStr) - 1; i++)
        tierStr[t++] = work[i];
    tierStr[t] = '\0';
    CS2U_Trim(tierStr);

    int tier = CS2U_TIER_NONE;
    if (StrEqual(tierStr, "root", false))
        tier = CS2U_TIER_ROOT;
    else if (StrEqual(tierStr, "admin", false))
        tier = CS2U_TIER_ADMIN;

    if (identity[0] == '\0' || tier == CS2U_TIER_NONE)
    {
        CS2U_Log("MENU-CONFIG-AUTH-SKIP %s='%s' (bad identity/tier)", keyName, value);
        return false;
    }

    if (isGroup)
        return CS2U_AuthAddGroup(identity, tier);
    return CS2U_AuthAddSteam(identity, tier);
}

bool CS2U_PermValue(const char[] value, bool &visible)
{
    if (StrEqual(value, "root", false))
    {
        visible = true;
        return true;
    }
    if (StrEqual(value, "hidden", false))
    {
        visible = false;
        return true;
    }
    return false;
}

bool CS2U_MenuCfgLoad(bool initial, char[] msg, int msgLen)
{
    CS2U_MenuCfgDefaults();
    g_sMenuCfgError[0] = '\0';
    g_bMenuCfgLoaded = true;

    char path[PLATFORM_MAX_PATH];
    CS2U_MenuCfgPath(path, sizeof(path));

    if (!FileExists(path))
    {
        Format(msg, msgLen, "menu.cfg absent, built-in layout in use: %s", path);
        CS2U_Log("MENU-CONFIG-DEFAULT path=%s", path);
        return true;
    }

    /* BOM-tolerant import, the same helper cs2unified.cfg uses.  ImportFromFile
     * does not strip a UTF-8 BOM, so a menu.cfg re-saved by Notepad failed to
     * parse here -- and the fallback used to clear the auth table with it. */
    static char menuRaw[8192];
    bool hadBom = false;
    bool menuTooLarge = false;
    KeyValues kv = new KeyValues("CS2UnifiedMenu");
    if (!CS2U_KvImportInto(kv, path, menuRaw, sizeof(menuRaw), hadBom, menuTooLarge))
    {
        delete kv;
        CS2U_MenuCfgFallback(menuTooLarge ? "too_large" : "parse");
        Format(msg, msgLen, "menu.cfg %s, default layout restored",
               menuTooLarge ? "is larger than the 8 KB reader" : "parse failed");
        return false;
    }
    if (hadBom)
        CS2U_Log("MENU-CONFIG-BOM path=%s (BOM stripped; layout and auth still apply)", path);

    int keys = 0;
    bool haveMenu = kv.JumpToKey("menu");
    if (haveMenu)
    {
        keys = CS2U_KvCount(kv);

        char buf[2048], err[192];
        err[0] = '\0';

        kv.GetString("advanced_default", buf, sizeof(buf), "0");
        g_bMenuAdvancedDefault = (StringToInt(buf) != 0);
        kv.GetString("confirm_destructive", buf, sizeof(buf), "0");
        g_bMenuConfirmDestructive = (StringToInt(buf) != 0);
        kv.GetString("telemetry", buf, sizeof(buf), "1");
        g_bMenuTelemetry = (StringToInt(buf) != 0);

        kv.GetString("perm.config", buf, sizeof(buf), "root");
        if (!CS2U_PermValue(buf, g_bPermConfig))
        {
            delete kv;
            CS2U_MenuCfgFallback("perm.config");
            Format(msg, msgLen, "menu.cfg rejected: perm.config must be root|hidden");
            return false;
        }
        /* 1.0.45 (docs\56 phase 2b-2): perm.diy is gone.  It gated the two DIY
         * preset slots, and those rows went with the presets; a key that gates
         * nothing is exactly what tools\\deadcode.ps1 exists to stop us keeping.
         * An old menu.cfg that still carries it is not rejected -- unknown keys in
         * the "menu" block have always been ignored, and rejecting on one would
         * brick an upgraded server's whole layout. */
        kv.GetString("perm.diag", buf, sizeof(buf), "root");
        if (!CS2U_PermValue(buf, g_bPermDiag))
        {
            delete kv;
            CS2U_MenuCfgFallback("perm.diag");
            Format(msg, msgLen, "menu.cfg rejected: perm.diag must be root|hidden");
            return false;
        }

        char orderKeys[6][24] = {
            "order.local", "order.feel", "order.move",
            "order.visual", "order.status", "order.config"
        };
        int orderCtx[6] = {
            CS2U_CTX_LOCAL, CS2U_CTX_FEEL, CS2U_CTX_MOVE,
            CS2U_CTX_VISUAL, CS2U_CTX_STATUS, CS2U_CTX_CONFIG
        };
        for (int i = 0; i < 6; i++)
        {
            char raw[2048];
            kv.GetString(orderKeys[i], raw, sizeof(raw), CS2U_MENU_CFG_ABSENT);
            if (StrEqual(raw, CS2U_MENU_CFG_ABSENT))
                continue;
            if (!CS2U_MenuCfgParseOrder(orderCtx[i], orderKeys[i], raw, err, sizeof(err)))
            {
                delete kv;
                CS2U_MenuCfgFallback(err);
                Format(msg, msgLen, "menu.cfg rejected: %s", err);
                return false;
            }
        }

        /* 1.0.74 (player-release): a menu.cfg written while the cs1.6 page existed
         * still carries an order.cs16 section.  That page is gone, so the whole
         * section is a retired item: one MENU-CFG-MIGRATE line, the rest of the
         * file (order, perms, auth) stays in force, no fallback. */
        char legacyOrderCs16[8];
        kv.GetString("order.cs16", legacyOrderCs16, sizeof(legacyOrderCs16), CS2U_MENU_CFG_ABSENT);
        if (!StrEqual(legacyOrderCs16, CS2U_MENU_CFG_ABSENT))
            CS2U_Log("MENU-CFG-MIGRATE order.cs16: retired (no cs1.6 page in %s)", CS2U_VERSION);

        /* Forward compatibility: an order list that predates a managed
         * parameter still gets a row for it (appended, never reordered). */
        for (int c = 0; c < CS2U_CTX_COUNT; c++)
            CS2U_OrderAppendMissing(c);

        /* 1.0.47 (docs\65 section 3.2): slot 1's stored order used to be
         * "order.presets".  That key is no longer read.  An unknown key inside the
         * menu block has always been ignored -- rejecting it would throw away the
         * operator's whole layout over a rename -- but it is said once in the log so
         * the next reader knows why the slot-1 list in the file appears to be
         * ignored and the built-in default is what renders. */
        char legacySlot1[8];
        kv.GetString("order.presets", legacySlot1, sizeof(legacySlot1), CS2U_MENU_CFG_ABSENT);
        if (!StrEqual(legacySlot1, CS2U_MENU_CFG_ABSENT))
            CS2U_Log("MENU-CFG-MIGRATE order.presets -> order.local (slot 1, old list ignored)");

        char visible[256];
        kv.GetString("visible.basic", visible, sizeof(visible), CS2U_MENU_CFG_ABSENT);
        if (!StrEqual(visible, CS2U_MENU_CFG_ABSENT))
        {
            for (int c = 0; c < CS2U_CTX_COUNT; c++)
                g_bBasicVisible[c] = false;
            char parts[CS2U_CTX_COUNT][24];
            int n = ExplodeString(visible, ",", parts, CS2U_CTX_COUNT, 24);
            for (int i = 0; i < n; i++)
            {
                CS2U_Trim(parts[i]);
                /* Slot 1 has had three names.  All of them are accepted so an
                 * operator's existing menu.cfg keeps working -- the slot never
                 * moved, only its meaning -- and the two retired spellings say so
                 * once in the log instead of silently doing the same thing
                 * (docs\65 section 3.4 item 3: no error, no whole-layout revert,
                 * one migration line). */
                if (StrEqual(parts[i], "vanilla", false)
                    || StrEqual(parts[i], "presets", false))
                {
                    g_bBasicVisible[CS2U_CTX_LOCAL] = true;
                    CS2U_Log("MENU-CFG-MIGRATE visible.basic: '%s' is slot 1 -> local",
                             parts[i]);
                }
                else if (StrEqual(parts[i], "local", false))   g_bBasicVisible[CS2U_CTX_LOCAL] = true;
                else if (StrEqual(parts[i], "feel", false))    g_bBasicVisible[CS2U_CTX_FEEL] = true;
                else if (StrEqual(parts[i], "move", false))    g_bBasicVisible[CS2U_CTX_MOVE] = true;
                else if (StrEqual(parts[i], "cs16", false))
                    CS2U_Log("MENU-CFG-MIGRATE visible.basic: item 'cs16' retired (no cs1.6 page in %s)",
                             CS2U_VERSION);
                else if (StrEqual(parts[i], "visual", false))  g_bBasicVisible[CS2U_CTX_VISUAL] = true;
                else if (StrEqual(parts[i], "status", false))  g_bBasicVisible[CS2U_CTX_STATUS] = true;
                else if (StrEqual(parts[i], "config", false))
                {
                    delete kv;
                    Format(err, sizeof(err), "visible.basic: config is advanced-only");
                    CS2U_MenuCfgFallback(err);
                    Format(msg, msgLen, "menu.cfg rejected: %s", err);
                    return false;
                }
                else
                {
                    delete kv;
                    Format(err, sizeof(err), "visible.basic: unknown context '%s'", parts[i]);
                    CS2U_MenuCfgFallback(err);
                    Format(msg, msgLen, "menu.cfg rejected: %s", err);
                    return false;
                }
            }
        }

    }

    int authKeys = 0;
    kv.Rewind();
    if (kv.JumpToKey("auth"))
    {
        authKeys = CS2U_KvCount(kv);

        /* Rejected BEFORE anything is mutated: with the auth clear moved to the
         * commit point below, a file that is valid but too large can no longer
         * leave its own entries behind in a table that the fallback then keeps. */
        if (keys + authKeys > CS2U_MENU_CFG_MAX_KEYS)
        {
            char reason[96];
            Format(reason, sizeof(reason), "too_many_keys %d>%d", keys + authKeys, CS2U_MENU_CFG_MAX_KEYS);
            delete kv;
            CS2U_MenuCfgFallback(reason);
            Format(msg, msgLen, "menu.cfg rejected: %s", reason);
            return false;
        }

        char prio[32];
        kv.GetString("priority", prio, sizeof(prio), "steamid");
        if (!StrEqual(prio, "steamid", false))
        {
            delete kv;
            CS2U_MenuCfgFallback("auth.priority");
            Format(msg, msgLen, "menu.cfg rejected: auth.priority must be steamid");
            return false;
        }

        /* COMMIT POINT (2026-12-10): the file passed the size and priority checks,
         * so from here its auth section is authoritative and the previous table is
         * dropped.  Every rejection above/below leaves the old table intact, which
         * is what keeps a layout mistake from silently downgrading permissions. */
        CS2U_AuthClear();
        kv.Rewind();
        if (kv.JumpToKey("auth") && kv.JumpToKey("steamids"))
        {
            if (kv.GotoFirstSubKey(false))
            {
                do
                {
                    char keyName[24], value[128];
                    kv.GetSectionName(keyName, sizeof(keyName));
                    kv.GetString(NULL_STRING, value, sizeof(value), "");
                    CS2U_ParseAuthEntry(value, false, keyName);
                }
                while (kv.GotoNextKey(false));
                kv.GoBack();
            }
            kv.GoBack();
        }

        kv.Rewind();
        if (kv.JumpToKey("auth") && kv.JumpToKey("groups"))
        {
            if (kv.GotoFirstSubKey(false))
            {
                do
                {
                    char keyName[24], value[128];
                    kv.GetSectionName(keyName, sizeof(keyName));
                    kv.GetString(NULL_STRING, value, sizeof(value), "");
                    CS2U_ParseAuthEntry(value, true, keyName);
                }
                while (kv.GotoNextKey(false));
                kv.GoBack();
            }
            kv.GoBack();
        }
    }
    else
    {
        /* A file that PARSED and has no auth section means "no list": keep the
         * documented flag-path behaviour (cs2u_auth.sp header).  A file that fails
         * to parse never reaches here -- those paths keep the previous table. */
        CS2U_AuthClear();
    }
    delete kv;

    g_bMenuCfgLoaded = true;
    CS2U_Log("MENU-CONFIG-OK initial=%d keys=%d steamids=%d groups=%d",
             initial ? 1 : 0, keys + authKeys, g_iAuthSteamCount, g_iAuthGroupCount);
    CS2U_Log("AUTH-RELOAD steamids=%d groups=%d strict=%d",
             g_iAuthSteamCount, g_iAuthGroupCount, g_bAuthStrict ? 1 : 0);
    Format(msg, msgLen, "menu.cfg loaded: keys=%d steamids=%d groups=%d",
           keys + authKeys, g_iAuthSteamCount, g_iAuthGroupCount);
    return true;
}

bool CS2U_MenuCfgReload(char[] msg, int msgLen)
{
    return CS2U_MenuCfgLoad(false, msg, msgLen);
}

void CS2U_MenuCfgNotify(int client)
{
    if (client <= 0 || client > MaxClients)
        return;
    if (g_sMenuCfgError[0] == '\0' || g_bClientCfgNotified[client])
        return;
    g_bClientCfgNotified[client] = true;
    CS2U_Reply(client, "[CS2Unified] 菜单配置校验失败，已回退默认布局（%s）。详见日志 MENU-CONFIG-FALLBACK。", g_sMenuCfgError);
}
