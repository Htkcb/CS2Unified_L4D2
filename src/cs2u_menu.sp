/**
 * cs2u_menu.sp -- two-level admin menu (常用 / 高级), v1.0.5.
 *
 * Layout contract (checked by tools/verify.ps1):
 *   - at most 7 content rows per page; #8 back/previous, #9 next;
 *   - exactly eight page contexts: root / local / feel / move / cs16 /
 *     visual / status / config; no third level (values are cycled in place);
 *     cs16 got its own page in 1.0.38 (it was a group on the move page);
 *     slot 1 is the local-assists page since 1.0.47 (docs\65; it was
 *     "presets", then "vanilla movement");
 *   - group header rows are ITEMDRAW_DISABLED (the only non-default style a
 *     paginated menu may use) and never end a page on their own;
 *   - the advanced view is root-tier only; ROOT rows are never rendered for
 *     an admin-tier caller, so no dead item is shown;
 *   - every select re-resolves identity (SteamID list > admin group) and logs
 *     AUTH-* / MENU-SELECT; a denied caller never sees a menu.
 */

#if defined _cs2u_menu_included
 #endinput
#endif
#define _cs2u_menu_included

#include "cs2u_auth.sp"
#include "cs2u_layout.sp"

#define CS2U_MENU_ROWS      7
#define CS2U_MENU_MAX_ROWS 64
#define CS2U_MENU_INFO_LEN 64
#define CS2U_MENU_DISP_LEN 192
#define CS2U_PREV_LABEL "上一页 / Previous"
#define CS2U_NEXT_LABEL "下一页 / Next"
#define CS2U_BACK_LABEL "返回 / Back"

/* 1.0.51 (docs\69): the client half no longer needs a client-side plugin.  The
 * only thing the server still asks a client is one STOCK engine cvar:
 *
 *   r_decals  -- max decal slots, three-argument ctor (NO flags), default 2048;
 *                engine.dll registers it at +0x33CEB0.  Setting it to 0 empties
 *                the pool, which removes the predictive impact decals that are
 *                the whole cost of a server-side split.  Always settable.
 *
 * It is deliberately NOT r_drawdecals: that one is registered WITH FCVAR_CHEAT
 * (0x4000 pushed at engine.dll +0x33DD35), so a player cfg cannot change it on
 * a server with sv_cheats 0 -- probing it would only report a value nobody can
 * move.  Facts and the flag arithmetic live in docs\69 section 2. */
#define CS2U_CLIENT_DECAL_CVAR   "r_decals"
#define CS2U_CLIENT_DECAL_ON     "2048"
#define CS2U_CLIENT_DECAL_OFF    "0"
#define CS2U_BMODE_AUTO   0
/* 1 = single-player TR-40 look: camera 1.00 x table, bullet +1.20 on top
 * (measured 2026-11-03: gaps 4.92 / 4.92 / 5.11 deg, mean 4.98 vs TR-40's
 * 5.225).  This replaces the old "single" CS2-native split, which nobody used:
 * it put the holes BELOW the crosshair.  Since 1.0.51 the "truthful decals"
 * part is the CLIENT's own choice (client\cs2u_client.cfg: r_decals 0) instead
 * of a client plugin -- see CS2U_BmodeRequirements().  The CS2-exact structure
 * has not gone away -- the recoil-structure row and the cs2_split preset still
 * own it. */
#define CS2U_BMODE_TR40   1
#define CS2U_BMODE_MULTI  2
/* Retired value from the 1.0.4/1.0.5 builds (the weak +0.30 climb).  Kept only
 * so an old persisted config keeps working: CS2U_BmodeBase migrates it to TR40. */
#define CS2U_BMODE_LEGACY_CLIMB 3

char g_sRowInfo[CS2U_MENU_MAX_ROWS][CS2U_MENU_INFO_LEN];
char g_sRowDisp[CS2U_MENU_MAX_ROWS][CS2U_MENU_DISP_LEN];
int  g_iRowStyle[CS2U_MENU_MAX_ROWS];
bool g_bRowHeader[CS2U_MENU_MAX_ROWS];
/* 1.0.50a (docs\65 §十.3): which layout group a row belongs to, or -1 for code-built
 * rows.  Pagination needs it to keep a small section together -- see CS2U_PackPages. */
int  g_iRowGroup[CS2U_MENU_MAX_ROWS];
/* docs\71: "start a new page at this row".  Only the local-assists page sets it,
 * because its two groups are different KINDS of promise (what happens to you vs
 * what happens to everyone) and the panel's budget would otherwise cut the 全服
 * group in half across two pages.  Every other page leaves it false and packs
 * exactly as before -- the flag is additive, not a new rule for everyone. */
bool g_bRowBreak[CS2U_MENU_MAX_ROWS];
int  g_iRowCount = 0;
bool g_bMenuDump = false;   /* sm_cs2u_menudump: build pages without a client */

int  g_iPageStart[16];
int  g_iPageEnd[16];
int  g_iPageCount = 0;

/* Trajectory-mode observation state (filled by the client decal query callbacks).
 * "on" means the client still has a non-empty decal pool, i.e. under a split its
 * wall holes are drawn on the camera axis and therefore contradict the hits. */
bool g_bDecalAnswered[MAXPLAYERS + 1];
bool g_bDecalsOn[MAXPLAYERS + 1];
bool g_bBmodePrompted = false;

void CS2U_MenuInit()
{
    /* Commands are registered in cs2u_core.sp; nothing to allocate here. */
}

/**
 * 1.0.23 -- forget what the previous occupant of this client slot answered.
 *
 * g_bDecalAnswered / g_bDecalsOn feed the cs2u_bmode AUTO policy through
 * CS2U_BmodeDecalsOn(): a client that has not answered yet counts as "decals
 * still on".  Neither array was cleared on disconnect, so a player who
 * re-joined into a slot used by a decal-off user was counted as OFF for the
 * ~5 s until the new probe answered -- which understated the visible-decal
 * fraction and could pick the TR-40 structure for a lobby that still sees the
 * lying holes.  (1.0.51: the probe moved from the Left4Neko aim-sync cvar to
 * the stock r_decals; the policy shape did not change.)
 */
void CS2U_BmodeForgetClient(int client)
{
    if (client < 1 || client > MaxClients)
        return;
    g_bDecalAnswered[client] = false;
    g_bDecalsOn[client] = false;
}

bool CS2U_MenuClientOk(int client)
{
    if (g_bMenuDump && client == 0)
        return true;
    return client > 0 && IsClientInGame(client);
}

/**
 * 1.0.23 -- the master switch must also cover an ALREADY-OPEN panel.
 *
 * Only the entry points used to check cs2u_enable (sm_cs2u, the chat alias and
 * CS2U_MenuOpen).  A panel opened before the operator flipped the switch stayed
 * fully live: every click still wrote a ConVar through CS2U_ParamSet and then
 * persisted it with CS2U_PersistLive, i.e. the documented "master switch for the
 * unified management layer" did not actually stop the layer.  Dimensioning the
 * menu page was not enough either -- the menus live 30 s and the setting can
 * change inside that window.
 *
 * Returns false and says why; the caller must not delete the Menu handle (the
 * select closes it and MenuAction_End does the delete).
 */
bool CS2U_MenuEnabled(int client)
{
    if (CS2U_IsEnabled())
        return true;
    CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
    return false;
}

/* ---- row buffer ---------------------------------------------------------- */

void CS2U_RowReset()
{
    g_iRowCount = 0;
}

void CS2U_RowAdd(const char[] info, const char[] disp, int style = ITEMDRAW_DEFAULT)
{
    if (g_iRowCount >= CS2U_MENU_MAX_ROWS)
        return;
    strcopy(g_sRowInfo[g_iRowCount], CS2U_MENU_INFO_LEN, info);
    strcopy(g_sRowDisp[g_iRowCount], CS2U_MENU_DISP_LEN, disp);
    g_iRowStyle[g_iRowCount] = style;
    g_bRowHeader[g_iRowCount] = false;
    g_iRowGroup[g_iRowCount] = -1;
    g_bRowBreak[g_iRowCount] = false;
    g_iRowCount++;
}

void CS2U_RowHeader(const char[] name)
{
    char disp[CS2U_MENU_DISP_LEN];
    Format(disp, sizeof(disp), "「%s」", name);
    CS2U_RowAdd("hdr", disp, ITEMDRAW_DISABLED);
    g_bRowHeader[g_iRowCount - 1] = true;
}

/* docs\71: put a page boundary in front of the header of `group` on the page
 * being built.  Called by the local-assists page after CS2U_AddOrderRows(), which
 * is the only place that knows which row opened which group: the header itself
 * carries g_iRowGroup == -1 (it is not a group member), so the scan walks back
 * over the contiguous header rows to find the first one.  A page that would open
 * with the break row is left alone -- a break at the very front is a blank page. */
void CS2U_RowBreakAtGroup(int group)
{
    int first = -1;
    for (int i = 0; i < g_iRowCount; i++)
    {
        if (g_iRowGroup[i] == group)
        {
            first = i;
            break;
        }
    }
    if (first < 0)
        return;

    int hdr = first;
    while (hdr > 0 && g_bRowHeader[hdr - 1])
        hdr--;
    if (hdr > 0)
        g_bRowBreak[hdr] = true;
}

/* Page boundaries: never let a group header end a page. A group that spans a
 * page boundary simply continues without repeating the header. */
/* What a row COSTS the panel (docs\64).
 *
 * Measured 2026-12-12 with MENU-EMIT on a live client, 9 items sent in both cases:
 *
 *   feel 3/3  rows=3  items=9   every row drawn, footer included
 *   feel 2/3  rows=7  items=9   drawing stops after row 6, footer dropped
 *
 * The third page's rows are all shorter than 72 bytes; the second page carries five
 * rows of 99-108 bytes. Same item count, same 24 px pitch -- so the panel's budget is
 * spent by ROW WIDTH, not by item count. A 96+ byte bilingual row is treated as
 * costing two rows here, which is the conservative reading of that measurement: it
 * makes a long-text page hold fewer rows so the footer always has room. Tune the
 * threshold with CS2U_LONG_ROW_BYTES if a later measurement says otherwise. */
#define CS2U_LONG_ROW_BYTES 96

/* The byte budget a page may spend before it is cut (docs\64).
 *
 * Two measurements bound it, both with items=9 sent:
 *   feel 3/3  3 rows, 4 empty pads        -> ~230 bytes of text, drawn completely
 *   feel 2/3  7 rows (107/108/99/108 + 3) -> ~520 bytes of text, drawing stopped
 *                                              after row 6 and dropped the footer
 * so the panel's real budget sits somewhere between those. 470 is the conservative
 * side of that window; MENU-PAGE logs the actual number per page so the next session
 * can tighten it from data instead of taste. Row COUNT stays capped at
 * CS2U_MENU_ROWS as well -- both limits apply. */
#define CS2U_PAGE_BUDGET_BYTES 470

/* The number the panel actually spends is neither items nor bytes: it is COLUMNS.
 *
 * Screenshots (2026-12-12) with items=9 sent every time:
 *   move 2/6  6 long rows  -> footer gone
 *   move 4/6  6 long rows + 1 pad -> "#8" sliced in half
 *   feel 3/3  3 short rows + 4 pads -> all 12 items drawn
 * UTF-8 bytes overstate a Chinese row by 1.5x (3 bytes, 2 columns) and understate an
 * English one, so the byte budget mis-classified exactly the rows that wrapped. A row
 * wider than the panel WRAPS and quietly eats a second line, which is what pushes the
 * footer out. Count columns: every multi-byte character is 2 columns, everything else
 * is 1. */
#define CS2U_ROW_COLS_MAX  66
#define CS2U_PAGE_COLS_BUDGET 300

int CS2U_RowCols(int row)
{
    int bytes = strlen(g_sRowDisp[row]);
    int wide = 0;
    for (int i = 0; i < bytes; i++)
    {
        int c = g_sRowDisp[row][i] & 0xFF;
        if (c >= 0xC0)      /* first byte of a multi-byte character */
            wide++;
    }
    /* UTF-8 wide characters are 3 bytes and 2 columns, ASCII is 1 and 1, so
     * columns = bytes - wide (one column saved per wide character). */
    return bytes - wide;
}

int CS2U_RowCost(int row)
{
    if (strlen(g_sRowDisp[row]) >= CS2U_LONG_ROW_BYTES)
        return 2;
    return (CS2U_RowCols(row) > CS2U_ROW_COLS_MAX) ? 2 : 1;
}

void CS2U_PackPages()
{
    g_iPageCount = 0;
    int start = 0;
    while (start < g_iRowCount && g_iPageCount < 15)
    {
        /* Fill by what the panel actually spends: rows AND text bytes (docs\64). */
        int end = start;
        int spent = 0;
        int spentBytes = 0;
        int spentCols = 0;
        int groupRun = 0;   /* rows of the LAST group placed on this page */
        while (end < g_iRowCount)
        {
            int cost = CS2U_RowCost(end);
            /* docs\71: an explicit boundary wins over the budget test, and it is
             * checked first so the group behind it always starts a page. */
            if (end > start && g_bRowBreak[end])
                break;
            int bytes = strlen(g_sRowDisp[end]);
            int cols = CS2U_RowCols(end);
            if (end > start && (spent + cost > CS2U_MENU_ROWS
                                || spentBytes + bytes > CS2U_PAGE_BUDGET_BYTES
                                || spentCols + cols > CS2U_PAGE_COLS_BUDGET))
                break;
            if (end == start || g_iRowGroup[end] != g_iRowGroup[end - 1])
                groupRun = 1;
            else
                groupRun++;
            spent += cost;
            spentBytes += bytes;
            spentCols += cols;
            end++;
        }
        if (end == start)
            end = start + 1;
        if (end - start > 1 && g_bRowHeader[end - 1])
            end--;
        /* 1.0.50a (docs\65 §十.3): a group that contributed exactly ONE row to this
         * page must not be separated from its siblings on the next one.  This is the
         * "speed-table switch" + "open the table" pair: the switch landed as the last
         * row of page 6 and its entry started page 7, so "put the entry under the
         * switch" was impossible no matter what the order said. */
        if (end - start > 1 && end < g_iRowCount
            && g_iRowGroup[end - 1] >= 0 && g_iRowGroup[end - 1] == g_iRowGroup[end]
            && groupRun == 1)
            end--;
        if (end <= start)
            break;
        g_iPageStart[g_iPageCount] = start;
        g_iPageEnd[g_iPageCount] = end;
        g_iPageCount++;
        start = end;
    }
    if (g_iPageCount == 0)
    {
        g_iPageStart[0] = 0;
        g_iPageEnd[0] = 0;
        g_iPageCount = 1;
    }
}

void CS2U_SetTitle(Menu m, const char[] base, int page)
{
    /* 1.0.46 (docs\65 §7): the page counter rides on the LAST title line instead of
     * becoming a third one.  Reason is the same measurement the padding removal
     * cites: the panel fits 11 lines (docs\64 ruler C: 2 title + 7 rows + #8 + #9),
     * so a 3-line title costs exactly one content row.  The cs1.6 page's base is two
     * lines, so appending "\n第 1/5 页" made it three and the last item fell off.
     * Keeping the title at most as many lines as its base costs nothing visually. */
    if (g_iPageCount > 1)
        SetMenuTitle(m, "%s  %d/%d", base, page + 1, g_iPageCount);
    else
        SetMenuTitle(m, "%s", base);
}

bool CS2U_InfoNeedsPage(const char[] info)
{
    return StrContains(info, "cyc:", false) == 0
        || StrContains(info, "act:", false) == 0
        || StrContains(info, "wpn:", false) == 0
        || StrContains(info, "env.", false) == 0;
}

void CS2U_MenuEmit(int client, Menu m, int page, const char[] ctx)
{
    if (g_bMenuDump)
    {
        PrintToServer("[MENU-DUMP] ctx=%s pages=%d rows=%d", ctx, g_iPageCount, g_iRowCount);
        for (int p = 0; p < g_iPageCount; p++)
        {
            PrintToServer("[MENU-DUMP]   page %d/%d rows=%d", p + 1, g_iPageCount,
                          g_iPageEnd[p] - g_iPageStart[p]);
            for (int row = g_iPageStart[p]; row < g_iPageEnd[p]; row++)
                PrintToServer("[MENU-DUMP]     %-24s | %s", g_sRowInfo[row], g_sRowDisp[row]);
        }
        delete m;
        return;
    }

    if (page < 0)
        page = 0;
    if (page >= g_iPageCount)
        page = g_iPageCount - 1;

    SetMenuPagination(m, MENU_NO_PAGINATION);

    int start = g_iPageStart[page];
    int end = g_iPageEnd[page];
    for (int row = start; row < end; row++)
    {
        char info[CS2U_MENU_INFO_LEN];
        strcopy(info, sizeof(info), g_sRowInfo[row]);
        if (CS2U_InfoNeedsPage(info))
            Format(info, sizeof(info), "%s:%d", g_sRowInfo[row], page);
        m.AddItem(info, g_sRowDisp[row], g_iRowStyle[row]);
    }
    /* 1.0.46 (docs\65 §7): NO blank padding rows.  They used to fill the page up to
     * CS2U_MENU_ROWS so every menu looked the same height -- but a padded page then
     * spent that height on a row that carries nothing, and the first row to fall off
     * the bottom is #9.  Measured on a live client (2026-12-12 13:13, cs1.6 switch
     * off): 6 content rows + 1 pad + #8 + #9, and #9 was gone -- i.e. 下一页 was
     * unreachable and the page looked truncated.  A short page now simply has fewer
     * items; the pager is always last and always visible. */
    char info[CS2U_MENU_INFO_LEN];
    if (page > 0)
    {
        Format(info, sizeof(info), "prev:%s:%d", ctx, page - 1);
        m.AddItem(info, CS2U_PREV_LABEL);
    }
    else
    {
        m.AddItem("back", CS2U_BACK_LABEL);
    }

    if (page + 1 < g_iPageCount)
    {
        Format(info, sizeof(info), "next:%s:%d", ctx, page + 1);
        m.AddItem(info, CS2U_NEXT_LABEL);
    }
    else
    {
        /* 第 9 项固定存在，末页只是置灰（docs\64 实测：2 行标题 + 7 行 +
         * 8 + 9 + 退出 = 12 行，面板全部画得下，所以 8/9 消失不是溢出，而是
         * 页脚行数随页面变化：末页原本干脆没有 #9、单页页面 #8 是"返回"）。
         * 位置恒定的菜单不用每次重新数格子。 */
        m.AddItem("pad", CS2U_NEXT_LABEL, ITEMDRAW_DISABLED);
    }

    SetMenuExitButton(m, true);

    /* docs\64: "按项数算预算"被真机否掉了 -- 第 3/3 页（3 行长文本 + 4 占位 + #8 +
     * #9 + 退出）12 项全画，第 2/3 页（7 行长文本 + #8 + #9 + 退出）只画到第 6 项。
     * 到底是"没发"还是"发了没画"，只能看这几个数：发出去的项数、以及超长行的字节数。 */
    int pageBytes = 0;
    int pageCols = 0;
    int pageWide = 0;
    for (int r = start; r < end; r++)
    {
        pageBytes += strlen(g_sRowDisp[r]);
        pageCols += CS2U_RowCols(r);
        if (CS2U_RowCols(r) > CS2U_ROW_COLS_MAX)
            pageWide++;
    }
    LogMessage("MENU-EMIT ctx=%s page=%d/%d rows=%d items=%d bytes=%d cols=%d wraps=%d",
               ctx, page + 1, g_iPageCount, end - start, m.ItemCount, pageBytes, pageCols, pageWide);
    for (int r = start; r < end; r++)
    {
        int dl = strlen(g_sRowDisp[r]);
        if (dl > 72)
            LogMessage("MENU-LONG ctx=%s row=%d bytes=%d", ctx, r, dl);
    }

    m.Display(client, 30);
}

/* ---- pager / dispatch ---------------------------------------------------- */

bool CS2U_MenuPager(int client, const char[] info)
{
    char parts[3][CS2U_MENU_INFO_LEN];
    if (ExplodeString(info, ":", parts, 3, sizeof(parts[])) < 3)
        return false;
    if (!StrEqual(parts[0], "prev") && !StrEqual(parts[0], "next"))
        return false;
    /* "weapons" is the weapon-speed sub-page, not a layout context: it has no
     * menu.cfg order and no CS2U_CTX_* id, so it is routed here instead of in
     * CS2U_MenuByCtx (which stays exactly eight contexts).  "env" is the same
     * shape (1.0.12). */
    if (StrEqual(parts[1], "weapons"))
        CS2U_MenuWeapon(client, StringToInt(parts[2]));
    else if (StrEqual(parts[1], "cs16w"))
        CS2U_MenuCs16Weapon(client, StringToInt(parts[2]));
    else if (StrEqual(parts[1], "env"))
        CS2U_MenuEnv(client, StringToInt(parts[2]));
    else
        CS2U_MenuByCtx(client, parts[1], StringToInt(parts[2]));
    return true;
}

void CS2U_MenuByCtx(int client, const char[] ctx, int page)
{
    if (StrEqual(ctx, "root"))         { CS2U_MenuRoot(client, page);         return; }
    if (StrEqual(ctx, "local"))        { CS2U_MenuLocal(client, page);        return; }
    if (StrEqual(ctx, "feel"))         { CS2U_MenuFeel(client, page);         return; }
    if (StrEqual(ctx, "move"))         { CS2U_MenuMove(client, page);         return; }
    if (StrEqual(ctx, "cs16"))         { CS2U_MenuCs16(client, page);         return; }
    if (StrEqual(ctx, "visual"))       { CS2U_MenuVisual(client, page);       return; }
    if (StrEqual(ctx, "status"))       { CS2U_MenuStatus(client, page);       return; }
    if (StrEqual(ctx, "config"))       { CS2U_MenuConfig(client, page);       return; }
    CS2U_MenuRoot(client, 0);
}

void CS2U_MenuOpen(int client)
{
    if (client <= 0 || !IsClientInGame(client))
        return;
    if (!CS2U_AuthCheck(client, "open"))
        return;

    CS2U_AuthLogOpen(client);
    CS2U_MenuCfgNotify(client);

    if (!g_bAdvInit[client])
    {
        g_bAdvInit[client] = true;
        g_bClientAdv[client] = g_bMenuAdvancedDefault
            && g_iClientTier[client] >= CS2U_TIER_ROOT;
    }
    if (g_bClientAdv[client] && g_iClientTier[client] < CS2U_TIER_ROOT)
        g_bClientAdv[client] = false;

    CS2U_MenuRoot(client, 0);
}

/* Static acceptance helper: build and print all eight pages without a client.
 * Used by sm_cs2u_menudump; MenuEmit deletes the synthetic Menu in dump mode. */
void CS2U_MenuDumpAll()
{
    g_bMenuDump = true;
    g_iClientTier[0] = CS2U_TIER_ROOT;
    strcopy(g_sClientAuthSource[0], sizeof(g_sClientAuthSource[]), "dump");
    g_bClientAdv[0] = true;

    char ctxs[8][16] = {
        "root", "local", "feel", "move", "cs16", "visual", "status", "config"
    };
    for (int i = 0; i < 8; i++)
        CS2U_MenuByCtx(0, ctxs[i], 0);

    /* The weapon-speed sub-page is not one of the eight contexts, so dump it
     * explicitly: an admin verifying "the table is reachable" reads one line. */
    CS2U_MenuWeapon(0, 0);
    /* 1.0.12: same for the environment page. */
    CS2U_MenuEnv(0, 0);
    /* 1.0.50 (docs\65 §十): and for the cs1.6 weapon table, whose page is bound to the
     * other file -- a dump that skipped it would leave the whole point untested. */
    CS2U_MenuCs16Weapon(0, 0);

    /* Second pass: the basic view (no DIY rows, no diagnostics/config, no
     * ROOT parameters) so both root row counts are verifiable. */
    g_bClientAdv[0] = false;
    CS2U_MenuByCtx(0, "root", 0);
    CS2U_MenuByCtx(0, "local", 0);
    CS2U_MenuByCtx(0, "status", 0);

    g_bMenuDump = false;
    g_bClientAdv[0] = false;
    g_iClientTier[0] = CS2U_TIER_ROOT;
    strcopy(g_sClientAuthSource[0], sizeof(g_sClientAuthSource[]), "console");
}

/* ---- shared labels ------------------------------------------------------- */

void CS2U_GroupName(int ctx, int group, char[] out, int maxlen)
{
    /* docs\56 phase 4: every header carries both languages. Kept as literal pairs
     * rather than a table because a group header is read in exactly one place and a
     * table would hide it from greps. */
    if (ctx == CS2U_CTX_FEEL)
        strcopy(out, maxlen, group == 0 ? "结构 / Structure" : "参数 / Parameters");
    else if (ctx == CS2U_CTX_MOVE)
    {
        if (group == 0)      strcopy(out, maxlen, "滑行 / Slide");
        else if (group == 1) strcopy(out, maxlen, "受伤减速 / Injury");
        else if (group == 2) strcopy(out, maxlen, "水面减速 / Water");
        else if (group == 4) strcopy(out, maxlen, "详细移动数值 / Per-weapon speeds");
        else if (group == 5) strcopy(out, maxlen, "环境适配 / Environment");
        else                 strcopy(out, maxlen, "速度与模型 / Speed & model");
    }
    else if (ctx == CS2U_CTX_CS16)
    {
        /* 2026-12-15 (docs\87): one header per subject so the cs1.6 page reads in
         * sections instead of one long Parameters group with a second header after
         * the shared layers.  Shared layers still work under either model. */
        if (group == 0)      strcopy(out, maxlen, "移动模型 / Model");
        else if (group == 1) strcopy(out, maxlen, "小跳与跳跃 / Duck pop & jump");
        else if (group == 2) strcopy(out, maxlen, "移动数值 / Movement tuning");
        else if (group == 3) strcopy(out, maxlen, "武器速度表 / Weapon table");
        else if (group == 4) strcopy(out, maxlen, "可选模型开关 / Optional model switches");
        else                 strcopy(out, maxlen, "共享层 / Shared with both models");
    }
    else if (ctx == CS2U_CTX_VISUAL)
        strcopy(out, maxlen, group == 0 ? "曳光 / Tracer" : "客户端呈现 / Client presentation");
    else if (ctx == CS2U_CTX_STATUS)
        strcopy(out, maxlen, group == 0 ? "状态 / Status" : "诊断 / Diagnostics");
    /* 1.0.47 (docs\65 section 3.3): the page's real dividing line is WHO does the
     * work.  A client row only echoes a command; a server row changes what the
     * server computes.  Filing them together is how a reader comes to believe the
     * server can press jump for them, which docs\65 measured it cannot.
     *
     * docs\71 (owner's instruction): the two groups are now named by SCOPE, not by
     * who runs the code, because "client / server" stopped describing the page the
     * moment a row existed that the SERVER runs for ONE player:
     *   个人 / Personal      -> what happens to the person who presses it
     *   全服 / Server-wide   -> one value that changes every player's physics
     * The per-player pop is the first row in the first group that the server
     * actually performs, so the old header would have filed it under "client" and
     * lied about who does the work. */
    else if (ctx == CS2U_CTX_LOCAL)
        strcopy(out, maxlen, group == 0 ? "个人 / Personal" : "全服 / Server-wide");
    else
        strcopy(out, maxlen, "配置与保存 / Config & Save");
}

int CS2U_KeyGroup(int ctx, const char[] key)
{
    if (ctx == CS2U_CTX_FEEL)
    {
        /* 2026-12-15 (docs\87): cs2u_bmode is the low-level policy knob under the same
         * Structure heading as the one-row ballistics profile (act:camratio). */
        if (StrEqual(key, "cvar:cs2u_bmode"))
            return 0;
        return StrContains(key, "act:", false) == 0 ? 0 : 1;
    }

    if (ctx == CS2U_CTX_MOVE)
    {
        if (StrEqual(key, "act:slide_tier"))
            return 0;
        /* 1.0.50a (docs\65 §十.3): the switch and the entry are ONE section -- two rows
         * that must not be separated by a page break.  The switch used to live in
         * "速度与模型" (group 3, fourteen rows, several pages), so the entry ended up on a
         * different page no matter where the order put it. */
        if (StrEqual(key, "act:weapon_speeds"))
            return 4;
        if (StrEqual(key, "act:env_adapt"))
            return 5;
        if (StrContains(key, "cvar:", false) == 0)
        {
            char cvar[CS2U_CVAR_LEN];
            strcopy(cvar, sizeof(cvar), key[5]);
            if (StrEqual(cvar, "cs2movement_weapon_speed_mode"))
                return 4;   /* 1.0.50a: with act:weapon_speeds, one section of two rows */
            if (StrEqual(cvar, "cs2movement_crouch_slide")
             || StrEqual(cvar, "cs2movement_crouch_slide_client")
             || StrEqual(cvar, "cs2movement_crouch_slide_time")
             || StrEqual(cvar, "cs2movement_crouch_slide_min_speed"))
                return 0;
            if (StrContains(cvar, "cs2movement_injury_", false) == 0)
                return 1;
            if (StrContains(cvar, "cs2movement_water_", false) == 0)
                return 2;
        }
        return 3;
    }

    if (ctx == CS2U_CTX_VISUAL)
        return StrContains(key, "act:client", false) == 0 ? 1 : 0;

    if (ctx == CS2U_CTX_CS16)
    {
        /* 2026-12-15 (docs\87): subjects, not registration order.  Act rows that open a
         * sub-page stay with the switch they belong to; shared cs2movement_* layers
         * keep their own group (they run under either model). */
        if (StrEqual(key, "act:model"))
            return 0;
        if (StrEqual(key, "act:cs16_weapons"))
            return 3;
        if (StrContains(key, "act:", false) == 0)
            return 0;
        if (StrContains(key, "cvar:cs2movement_", false) == 0)
            return 5;
        if (StrContains(key, "cvar:cs16movement_", false) == 0)
        {
            char cvar[CS2U_CVAR_LEN];
            strcopy(cvar, sizeof(cvar), key[5]);
            if (StrEqual(cvar, "cs16movement_duck_pop")
             || StrEqual(cvar, "cs16movement_duck_pop_mode")
             || StrEqual(cvar, "cs16movement_jump_buffer")
             || StrEqual(cvar, "cs16movement_jumpspeed"))
                return 1;
            if (StrEqual(cvar, "cs16movement_weapons_enable"))
                return 3;
            if (StrEqual(cvar, "cs16movement_duck_slide")
             || StrEqual(cvar, "cs16movement_duck_air")
             || StrEqual(cvar, "cs16movement_air_duck"))
                return 4;
            return 2;
        }
        return 1;
    }

    if (ctx == CS2U_CTX_STATUS)
        return (StrContains(key, "act:diag_", false) == 0
             || StrEqual(key, "act:auth_log")) ? 1 : 0;

    /* docs\71: two groups, one rule -- whose key is the permission slip.
     *   group 0  个人 / Personal     the two *_hold switches + the two echo rows
     *   group 1  全服 / Server-wide  the two *_auto switches + the three old KZ ones
     * The echo rows (bhop_bind / cj_auto) are personal by definition: they print a
     * command for the client to paste, nothing on the server changes. */
    if (ctx == CS2U_CTX_LOCAL)
    {
        if (StrContains(key, "cvar:", false) == 0)
        {
            if (StrEqual(key, "cvar:cs16movement_bhop_hold")
             || StrEqual(key, "cvar:cs16movement_duck_pop_hold"))
                return 0;
            return 1;
        }
        return 0;
    }

    return 0;
}

void CS2U_BmodeName(int mode, char[] out, int maxlen)
{
    /* docs\56 phase 4b: both languages here too -- this string is the value half of
     * the act:bmode row, and a row that mixes a bilingual label with a Chinese-only
     * value reads like a half-finished translation. Kept short: baseName[] is 32
     * bytes in the renderer, and the engine clips long rows mid-word. */
    if (mode == CS2U_BMODE_TR40)        strcopy(out, maxlen, "单人·TR-40 / single");
    else if (mode == CS2U_BMODE_MULTI)  strcopy(out, maxlen, "多人 / multi");

    else                                strcopy(out, maxlen, "自动 / auto");
}

/* Actual structure read back from the live cvars: camera scale vs bullet scale.
 * This is the number the player can compare with the decals; the base mode in
 * cs2u_bmode alone does not prove a preset did not overwrite the seven values. */
void CS2U_BmodeScales(char[] out, int maxlen)
{
    float cam = CS2U_CvFloat("cs2feel_recoil_scale") * CS2U_CvFloat("cs2feel_recoil_view_scale");
    float bullet = cam;
    /* 1.0.52: cs2feel_ballistics_scale is a FRACTION OF THE VISIBLE PUNCH (its own
     * help text: "the offset is (this / recoil_scale) * m_vecPunchAngle"), not a
     * table-unit delta.  Adding it to the camera scale was wrong by the view
     * factor: with view 1.394 it read 1.177 for a structure that really delivers
     * 1.394 x (1 - 0.156).  Measured on the bed 2026-12-12. */
    if (CS2U_CvInt("cs2feel_ballistics_mode") != 0)
    {
        float recoil = CS2U_CvFloat("cs2feel_recoil_scale");
        float s = (FloatAbs(recoil) > 0.000001)
                ? (CS2U_CvFloat("cs2feel_ballistics_scale") / recoil) : 0.0;
        bullet = cam * (1.0 + s);
    }
    /* %.2f truncates on SourcePawn floats (1.299999 -> 1.29); nudge so the row
     * agrees with the chat text and with the documented 1.30. */
    Format(out, maxlen, "相机 %.2f / 弹道 %.2f", cam + 0.0005, bullet + 0.0005);
}

/* Compact "1.00/1.30" for menu rows (the client truncates long CJK rows). */
void CS2U_BmodeScalesShort(char[] out, int maxlen)
{
    float cam = CS2U_CvFloat("cs2feel_recoil_scale") * CS2U_CvFloat("cs2feel_recoil_view_scale");
    float bullet = cam;
    if (CS2U_CvInt("cs2feel_ballistics_mode") != 0)
    {
        float recoil = CS2U_CvFloat("cs2feel_recoil_scale");
        float s = (FloatAbs(recoil) > 0.000001)
                ? (CS2U_CvFloat("cs2feel_ballistics_scale") / recoil) : 0.0;
        bullet = cam * (1.0 + s);
    }
    Format(out, maxlen, "%.2f/%.2f", cam + 0.0005, bullet + 0.0005);
}

/* 1.0.51 (docs\69): CS2U_BmodeExpectedRatio() is gone.  It produced the ratio
 * the CLIENT module should apply (ballistics_scale / recoil_scale), which only
 * ever had one consumer -- the Left4Neko aim-sync query.  With the client half
 * reduced to a stock decal switch there is no client-side number to compare
 * against, and a function nothing calls is exactly what tools\deadcode.ps1 is
 * meant to stop.  The server structure itself is still published by
 * CS2U_BmodeScales() below. */

/* What the cvars currently implement (as opposed to what cs2u_bmode asks for).
 * 1.0.45 phase 4b: bilingual. The renderer no longer compares these strings to
 * decide "does the live structure match the strategy" -- it asks the predicates
 * below (see RenderActRow), so wording can never drive behaviour. */
void CS2U_BmodeActualName(char[] out, int maxlen)
{
    if (!CS2U_RecoilIsOn())
        strcopy(out, maxlen, "关闭 / off");
    else if (CS2U_RecoilIsClimb())
        strcopy(out, maxlen, "爬升 / climb");
    else if (CS2U_RecoilIsSplit())
        strcopy(out, maxlen, "分离 / split");
    else
        strcopy(out, maxlen, "匹配 / matched");
}

/* ---- camera / bullet: TWO positions, and the ratio the client needs ------
 *
 * 1.0.52 (docs\70).  The whole separation space is two numbers:
 *
 *     camera = recoil_scale * recoil_view_scale * table
 *     bullet = camera + ballistics_scale * table
 *
 * Two positions:
 *   VANILLA  camera 1.00 / bullet 1.00   -- matched, the engine's own behaviour
 *   CS2      camera 1.600 / bullet 4.1993 -- peak-normalised split measured on
 *            CS2 1.42.0.1 (docs\82): AK-47 30 shots, aim peak 5.529408 deg,
 *            CsViewPunchAngle peak 2.106816 deg, bullet/camera = 2.624533.
 *            The camera 1.600 is the amplitude the owner already validated;
 *            the bullet is 1.600 * 2.624533 = 4.1993 so the ratio matches the
 *            measured peak.  The two channels are NOT a constant ratio in CS2
 *            (steady mean 2.40, least-squares 2.55); this single coefficient is
 *            a peak-normalised approximation, and the absolute write->consume
 *            delivery was not re-measured (docs\82 5.4).  The old 1.23 ratio
 *            (getpos aim angle mistaken for the rendering camera) is void.
 *
 * The client module (client_src\cs2u_client, getter-only patch) needs exactly
 * one number:  ratio = (bullet - camera) / camera = +1.6246 for CS2, 0 for
 * vanilla.  It is published to clients through the REPLICATED cvar
 * cs2u_aim_ratio on every apply and at boot, so a loaded client follows the
 * server without an ini, a file watch or per-shot traffic. */
#define CS2U_RATIO_COUNT   3
#define CS2U_RATIO_EPS     0.004
/* 1.0.53: the split direction was inverted -- CS2's AK spray climbs MORE than
 * the view does, holes end up ABOVE the crosshair.  The 1.0.52 pair put the
 * larger number on the camera, which the owner rejected in game. */
/* 1.0.81 (docs\82): CS2 1.42.0.1 measured with CPlayer_CameraServices.
 * CsViewPunchAngle.  Keep the owner-validated camera anchor 1.600 and set the
 * bullet to 1.600 * 2.624533 = 4.1993.  sm_cs2u_split and its pattern bound
 * were raised to match; the 多人 preset uses the camera anchor for both
 * (1.60/1.60, ratio 0, "所见即所中"; 2026-12-14: 压枪量 = 相机量, not 弹道量). */
#define CS2U_CS2_CAM       1.600
#define CS2U_CS2_BULLET    4.1993    /* = CAM * 2.624533 (docs\82 AK-47 peak
                                      * normalised bullet/camera; 1.23 is void) */

/* Runtime-overridable pattern amplitude (sm_cs2u_split [camera] [pattern]).
 * The compile-time constant is the measured preset; the dial stays because the
 * write->consume delivery of the absolute magnitude was never cleanly measured. */
float g_fPatternScale = CS2U_CS2_BULLET;
float CS2U_TableDegrees()
{
    /* Nominal degrees of the 30-shot AK table (36 rows summed as the field
     * accumulator sees them).  Used for the chat readout only, never for math. */
    return 4.995;
}
float CS2U_PatternScale()
{
    return g_fPatternScale;
}
void CS2U_SetPatternScale(float v)
{
    if (v >= 0.50 && v <= 5.0)
        g_fPatternScale = v;
}

/* The bullet pattern's nominal amplitude.  Pinned on purpose: the split dial
 * (sm_cs2u_split) moves the CAMERA only, the way CS2 lets the view follow part
 * of an aim punch that the bullets take in full. */

void CS2U_RatioPreset(int idx, float &camK, float &bulletM, char[] name, int len)
{
    if (idx == 1)      { camK = CS2U_CS2_CAM; bulletM = CS2U_CS2_BULLET;
                         strcopy(name, len, "CS2（1.60/4.20，弹道在上）"); }
    else if (idx == 2) { camK = CS2U_CS2_CAM; bulletM = CS2U_CS2_CAM;
                         strcopy(name, len, "多人（1.60/1.60，所见即所中）"); }
    else               { camK = 1.0;           bulletM = 1.0;
                         strcopy(name, len, "原版（引擎原生后坐，插件不介入）"); }
}

/* What the live cvars implement, or -1 for a hand-written structure. */
int CS2U_RatioCurrent()
{
    float cam = CS2U_CvFloat("cs2feel_recoil_scale") * CS2U_CvFloat("cs2feel_recoil_view_scale");
    float bullet = cam;
    if (CS2U_CvInt("cs2feel_ballistics_mode") != 0)
    {
        float recoil = CS2U_CvFloat("cs2feel_recoil_scale");
        float s = (FloatAbs(recoil) > 0.000001)
                ? (CS2U_CvFloat("cs2feel_ballistics_scale") / recoil) : 0.0;
        bullet = cam * (1.0 + s);
    }
    for (int i = 0; i < CS2U_RATIO_COUNT; i++)
    {
        float k, m;
        char name[48];
        CS2U_RatioPreset(i, k, m, name, sizeof(name));
        if (FloatAbs(cam - k) <= CS2U_RATIO_EPS && FloatAbs(bullet - m) <= CS2U_RATIO_EPS)
            return i;
    }
    return -1;
}

void CS2U_RatioLabel(char[] out, int maxlen)
{
    char scales[32];
    CS2U_BmodeScalesShort(scales, sizeof(scales));
    int idx = CS2U_RatioCurrent();
    if (!CS2U_RecoilIsOn())
    {
        Format(out, maxlen, "关闭 / off（cs2feel 未启用）");
        return;
    }
    if (idx < 0)
    {
        Format(out, maxlen, "相机/弹道 cam/bullet %s（自定义 / custom，切换 / cycle）", scales);
        return;
    }
    float k, m;
    char name[48];
    CS2U_RatioPreset(idx, k, m, name, sizeof(name));
    Format(out, maxlen, "%s（切换 / cycle）", name);
}

/* Publish ratio = (bullet - camera) / camera through the REPLICATED cvar the
 * client module reads.  Called after every write of the seven feel cvars and at
 * map start; a storage failure here is not fatal (clients fall back to 0). */
int  g_iAimRatioGen = 0;
int  g_iUViewOnly[MAXPLAYERS + 1];      /* -1 unknown / 0 normal / 1 view-only weapon */
int  g_iUViewOnlyGen[MAXPLAYERS + 1];
float g_fUViewOnlySent[MAXPLAYERS + 1]; /* GetGameTime() of the last per-client ratio send */
#define CS2U_VIEWONLY_RESEND_SECS 2.0   /* self-heal when the client module is injected late */

/* The engine applies (ballistics_scale / recoil_scale) x punch to the shot,
 * so THAT is the number the client must multiply by (1 + r).  Dividing by
 * the camera scale instead (1.0.52 build) under-reported it whenever
 * view_scale != 1 and left the client under-scaling: measured on the bed
 * 2026-12-12 (client log "RATIO not found" then no visible split). */
void CS2U_AimRatioText(char[] text, int maxlen)
{
    float recoil = CS2U_CvFloat("cs2feel_recoil_scale");
    float ratio = 0.0;

    if (CS2U_RecoilIsOn() && CS2U_CvInt("cs2feel_ballistics_mode") != 0
        && FloatAbs(recoil) > 0.000001)
        ratio = CS2U_CvFloat("cs2feel_ballistics_scale") / recoil;
    if (FloatAbs(ratio) < 0.000001)
        ratio = 0.0;
    /* Format truncates; round to 6 decimals so 1.6246f prints as 1.624600. */
    ratio += (ratio >= 0.0 ? 0.0000005 : -0.0000005);
    Format(text, maxlen, "%.6f", ratio);
}

/* 1.0.81 view-only channel: this client holds a view-only weapon (AWP / SSG08
 * host classes), so the client fire hook must use r = -1 (cancel the punch it
 * would otherwise add).  SendConVarValue replicates cs2u_aim_ratio to this ONE
 * client without changing the server cvar, so other players keep the normal
 * split ratio.  Re-sent when the weapon or the server ratio changes. */
void CS2U_ViewOnlyReset(int client)
{
    if (client < 0 || client > MaxClients) return;
    g_iUViewOnly[client] = -1;
    g_iUViewOnlyGen[client] = -1;
    g_fUViewOnlySent[client] = 0.0;
}

/* A listen-server host is both server and client.  SourceMod's per-client
 * SendConVarValue does not reach that host (measured 2026-12-14 on the
 * client-hosted server: server M5/M6 showed viewonly=1 while the host's
 * cs2u_aim_ratio stayed 1.6246), so for the host set the global cvar instead and
 * immediately re-send every remote client its own value.  A solo listen server
 * counts as the host even if GetClientIP() spells loopback differently. */
bool CS2U_IsListenHostClient(int client)
{
    if (g_bEnvDedicated) return false;
    char ip[32];
    GetClientIP(client, ip, sizeof(ip), false);
    if (StrEqual(ip, "loopback", false) || StrEqual(ip, "127.0.0.1", false) || StrEqual(ip, "::1", false))
        return true;
    int humans = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && !IsFakeClient(i))
        {
            humans++;
            if (humans > 1) return false;
        }
    }
    return true;
}

void CS2U_SendRatioValue(int client, const char[] text)
{
    if (!CS2U_IsListenHostClient(client))
    {
        SendConVarValue(client, g_cvUAimRatio, text);
        return;
    }
    SetConVarString(g_cvUAimRatio, text);
    /* the global set also hit remote clients; give each its own state back */
    for (int i = 1; i <= MaxClients; i++)
    {
        if (i == client || !IsClientInGame(i) || IsFakeClient(i)) continue;
        char other[24];
        if (g_iUViewOnly[i] == 1) strcopy(other, sizeof(other), "-1.000000");
        else CS2U_AimRatioText(other, sizeof(other));
        SendConVarValue(i, g_cvUAimRatio, other);
        g_fUViewOnlySent[i] = GetGameTime();
    }
}

void CS2U_ViewOnlyTick(int client)
{
    if (client < 1 || client > MaxClients) return;
    if (!IsClientInGame(client) || IsFakeClient(client)) return;
    if (g_cvUAimRatio == null) return;

    int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
    char cls[64];
    cls[0] = '\0';
    if (weapon > 0 && IsValidEntity(weapon))
        GetEdictClassname(weapon, cls, sizeof(cls));
    int want = (StrEqual(cls, "weapon_sniper_awp", false)
             || StrEqual(cls, "weapon_sniper_scout", false)) ? 1 : 0;

    float now = GetGameTime();
    bool changed = (g_iUViewOnly[client] != want || g_iUViewOnlyGen[client] != g_iAimRatioGen);
    bool resend = (g_fUViewOnlySent[client] <= 0.0
                || now < g_fUViewOnlySent[client]
                || now - g_fUViewOnlySent[client] >= CS2U_VIEWONLY_RESEND_SECS);
    if (!changed && !resend)
        return;

    char text[24];
    if (want)
        strcopy(text, sizeof(text), "-1.000000");
    else
        CS2U_AimRatioText(text, sizeof(text));
    CS2U_SendRatioValue(client, text);
    g_iUViewOnly[client] = want;
    g_iUViewOnlyGen[client] = g_iAimRatioGen;
    g_fUViewOnlySent[client] = now;
}

void CS2U_PublishAimRatio()
{
    char text[24];
    CS2U_AimRatioText(text, sizeof(text));
    if (g_cvUAimRatio != null)
        SetConVarString(g_cvUAimRatio, text);
    g_iAimRatioGen++;
    /* the global replicate just overwrote the per-client override on view-only
       holders; put r = -1 back right away */
    float now = GetGameTime();
    for (int i = 1; i <= MaxClients; i++)
    {
        if (g_iUViewOnly[i] == 1 && g_cvUAimRatio != null
            && IsClientInGame(i) && !IsFakeClient(i))
        {
            CS2U_SendRatioValue(i, "-1.000000");
            g_iUViewOnlyGen[i] = g_iAimRatioGen;
            g_fUViewOnlySent[i] = now;
        }
    }
}

bool CS2U_RatioApply(float camK, float bulletM, char[] msg, int maxlen)
{
    char err[128], persistMsg[128];
    char viewS[16], ballS[16];
    /* recoil_scale is pinned to 1.0, so the engine's own fraction
     * (ballistics_scale / recoil_scale) is simply ballistics_scale.  The value to
     * write is therefore bullet/camera - 1, NOT bullet - camera: cs2feel reads
     * it as a fraction of the visible punch (see its help text). */
    float ratio = (FloatAbs(camK) > 0.000001) ? (bulletM / camK - 1.0) : 0.0;
    bool separated = (FloatAbs(ratio) > CS2U_RATIO_EPS);

    /* %.4f keeps the measured ratio (1.6246) through the ConVar string round
     * trip, so CS2U_RatioCurrent() still recognises its own position after a
     * reload (the view side %.3f and the 0.004 EPS cover the rounding). */
    Format(viewS, sizeof(viewS), "%.3f", camK);
    /* Format truncates; round 1.6245625 to 1.6246 (same as Cmd_Split). */
    float ratioOut = ratio + (ratio >= 0.0 ? 0.00005 : -0.00005);
    Format(ballS, sizeof(ballS), "%.4f", ratioOut);

    /* 1.0.58: the 原版 position used to write cs2feel_recoil_mode 1 with scale
     * 1.0, i.e. it still stamped the CS2 punch table onto the engine -- the owner
     * saw a spray pattern in "vanilla" (2026-12-12 20:06).  Vanilla now means the
     * feel layer writes NOTHING: recoil_mode 0, ballistics off, ratio 0, so the
     * engine's own recoil is what you get. */
    bool vanilla = (!separated && FloatAbs(camK - 1.0) <= 0.0005);

    if (!CS2U_ParamSetValue("cs2feel_enable", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_mode", vanilla ? "0" : "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_scale", "1.000", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_view_scale", viewS, err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_mode", separated ? "1" : "0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_scale", separated ? ballS : "0.000", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_yaw", separated ? "1" : "0", err, sizeof(err)))
    {
        Format(msg, maxlen, "rejected: %s", err);
        return false;
    }
    if (!CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
    {
        Format(msg, maxlen, "applied, but writing the config failed: %s", persistMsg);
        return false;
    }
    CS2U_PublishAimRatio();
    /* SourcePawn's Format has no '+' flag: it prints "%+.3f" literally (measured
     * 2026-12-12 on the bed, 1.0.52).  Spell the sign out instead. */
    Format(msg, maxlen, "相机 %.3f / 弹道 %.3f（view %.3f，ballistics %s%.4f，ratio %s%.4f）",
           camK, separated ? bulletM : camK, camK,
           ratio < 0 ? "-" : "+", FloatAbs(ratioOut),
           ratio < 0 ? "-" : "+", FloatAbs(ratioOut));
    return true;
}

void CS2U_RatioAdvice(int client, float camK, float bulletM)
{
    if (FloatAbs(bulletM - camK) <= CS2U_RATIO_EPS)
        return;
    CS2U_Reply(client, "分离已生效：弹孔按弹道走（需要客户端模块；没装的客户端弹孔仍画在相机方向）。");
    CS2U_Reply(client, "模块状态：视觉与准星 → 客户端呈现 → 检测模块；未装时可用 r_decals 0 关掉那排错孔。");
}

void CS2U_ActionRatio(int client)
{
    int cur = CS2U_RatioCurrent();
    int next = (cur + 1) % CS2U_RATIO_COUNT;
    if (cur < 0)
        next = 1;                    /* custom -> CS2, not back to vanilla */
    float camK, bulletM;
    char name[48], msg[256];
    CS2U_RatioPreset(next, camK, bulletM, name, sizeof(name));

    if (!CS2U_RatioApply(camK, bulletM, msg, sizeof(msg)))
    {
        CS2U_Reply(client, "切换失败：%s", msg);
        return;
    }
    /* The stored trajectory mode would otherwise keep claiming TR-40/multi while
     * the seven cvars say something else -- the same rule the recoil row uses. */
    char err[64];
    CS2U_ParamSetValue("cs2u_bmode", "0", err, sizeof(err));
    CS2U_Reply(client, "OK: %s -> %s", name, msg);
    CS2U_RatioAdvice(client, camK, bulletM);
    CS2U_ActionLog("menu-ratio idx=%d cam=%.3f bullet=%.3f by=%d", next, camK, bulletM, client);
}

void CS2U_SlideTier(char[] out, int maxlen)
{
    int idx = CS2U_ParamFind("cs2movement_crouch_slide_time");
    char cur[32];
    strcopy(cur, sizeof(cur), "?");
    if (idx >= 0)
        CS2U_ParamCurrent(idx, cur, sizeof(cur));
    strcopy(out, maxlen, cur);
}

/* ---- applicability / group headers --------------------------------------- */

bool CS2U_Advanced(int client)
{
    return g_bClientAdv[client] && g_iClientTier[client] >= CS2U_TIER_ROOT;
}

bool CS2U_KeyApplicable(int client, int ctx, const char[] key)
{
    if (StrContains(key, "cvar:", false) == 0)
    {
        int idx = CS2U_ParamFind(key[5]);
        if (idx < 0)
            return false;
        if (g_iParamAccess[idx] == PARAM_ACCESS_ROOT && g_iClientTier[client] < CS2U_TIER_ROOT)
            return false;
        /* 1.0.38: the cs1.6 knobs only exist while the cs1.6 layer is live.  This
         * reads the cache filled by CS2U_MenuCs16 (one refresh per page build),
         * and it is the same predicate the page uses to decide whether to print
         * the collapsed explanation, so the two can never disagree.
         *
         * docs\56 phase 3: narrowed to the cs16movement_* keys.  The shared layers
         * appended to this page (water / injury / engine speed / duck / sustain /
         * global) act on the SetupMove and CheckParameters chain, which runs under
         * EITHER model -- collapsing them whenever the cs1.6 layer is off (its
         * default) would hide working controls in the cs2 mode that uses them. */
        if (ctx == CS2U_CTX_CS16 && !CS2U_LayerIsLive(CS2U_LAYER_CS16)
            && StrContains(key, "cs16movement_", false) >= 0)
            return false;
        /* 1.0.47 (docs\65): the same rule for the local-assists page -- its three
         * switches ARE cs16movement_* cvars, so with the cs16 layer dead they would
         * be rows that flip a value nothing reads.  The page prints the layer line
         * and the hint that names the gate instead (CS2U_MenuLocal). */
        if (ctx == CS2U_CTX_LOCAL && !CS2U_LayerIsLive(CS2U_LAYER_CS16)
            && StrContains(key, "cs16movement_", false) >= 0)
            return false;
        return true;
    }

    if (StrContains(key, "act:", false) == 0)
    {
        char id[32];
        strcopy(id, sizeof(id), key[4]);
        if (CS2U_ActionCtx(id) != ctx)
            return false;
        if (StrContains(id, "diag_", false) == 0 || StrEqual(id, "auth_log"))
            return CS2U_Advanced(client) && g_bPermDiag;
        if (ctx == CS2U_CTX_CONFIG)
            return CS2U_Advanced(client) && g_bPermConfig;
        if (StrEqual(id, "slide_tier"))
            return g_iClientTier[client] >= CS2U_TIER_ADMIN;
        /* 1.0.12: E-8 -- a GENERIC admin must not even SEE this row, not just
         * bounce off the page.  Same tier the page and the command enforce. */
        if (StrEqual(id, "env_adapt"))
            return g_iClientTier[client] >= CS2U_TIER_ROOT;
        return true;
    }

    return false;
}

/* ---- row renderers ------------------------------------------------------- */

void CS2U_RenderCvarRow(int idx)
{
    char label[96], value[32], disp[CS2U_MENU_DISP_LEN], info[CS2U_MENU_INFO_LEN];
    CS2U_ParamLabelZh(idx, label, sizeof(label));
    CS2U_ParamValueZh(idx, value, sizeof(value));
    /* docs\56 phase 4: 中文 + English on every row. The Chinese half is the operator's
     * label, the English half is g_sParamLabel[] -- the same string CS2U_ParamAdd() was
     * given, so there is no second copy to drift. One format string here covers all 53
     * managed parameters.
     *
     * The hint is deliberately short: a row now carries two labels, and the engine
     * caps how much a menu item may display. "（点此切换 / click to cycle）" would push
     * long rows over that cap and the text would be clipped mid-word by the engine, not
     * by us -- so the long form stays in the page title where it appears once. */
    Format(disp, sizeof(disp), "%s / %s：%s（切换 / cycle）%s",
           label, g_sParamLabel[idx], value,
           g_iParamAccess[idx] == PARAM_ACCESS_ROOT ? " [ROOT]" : "");
    Format(info, sizeof(info), "cyc:%d", idx);
    CS2U_RowAdd(info, disp);
}

/* docs\56: one source of truth for the first row's text, because it is rendered in
 * two places (the root page builds the row itself, and RenderActRow would render it
 * if it ever moves into menu.cfg's order). Two copies would drift on the first edit. */
void CS2U_MovementSourceDisp(char[] out, int maxlen)
{
    int src = (g_cvUMovementSource != null) ? GetConVarInt(g_cvUMovementSource) : 1;
    char now[32];
    strcopy(now, sizeof(now), src == 2 ? "cs1.6" : (src == 0 ? "原版 vanilla" : "cs2"));
    Format(out, maxlen, "移动源 / Movement source: %s（点此切换 / click to cycle）", now);
}

/* One line per click that reached a handler and matched nothing. Cheap, and it turns
 * "点了没反应" from a screenshot hunt into a grep (docs\64 §5). */
void CS2U_NoteUnhandled(int client, const char[] ctx, const char[] info)
{
    LogMessage("MENU-UNHANDLED ctx=%s info=%s client=%d", ctx, info, client);
}

void CS2U_RenderActRow(const char[] rawId, int client = 0)
{
    char disp[CS2U_MENU_DISP_LEN], info[CS2U_MENU_INFO_LEN];

    /* The emitter appends ":<page>" to every act:/cyc:/wpn:/env. row (see
     * CS2U_InfoNeedsPage), so a caller that passes the raw item text hands us
     * "movementsource:0" and every StrEqual below misses. Strip it first -- this is
     * exactly why the vanilla page's "click to cycle" did nothing (docs\64 §5). */
    char id[32];
    char parts[2][CS2U_MENU_INFO_LEN];
    if (ExplodeString(rawId, ":", parts, 2, sizeof(parts[])) >= 2)
        strcopy(id, sizeof(id), parts[0]);
    else
        strcopy(id, sizeof(id), rawId);

    if (StrEqual(id, "movementsource"))
    {
        CS2U_MovementSourceDisp(disp, sizeof(disp));
    }
    else if (StrEqual(id, "recoil"))
    {
        char label[96];
        CS2U_RecoilLabel(label, sizeof(label));
        Format(disp, sizeof(disp), "后坐结构 / Recoil: %s（切换 / cycle）", label);
    }
    else if (StrEqual(id, "bmode"))
    {
        char baseName[32], actualName[32], scales[32];
        int base = CS2U_BmodeBase();
        CS2U_BmodeName(base, baseName, sizeof(baseName));
        CS2U_BmodeActualName(actualName, sizeof(actualName));
        CS2U_BmodeScalesShort(scales, sizeof(scales));
        /* docs\56 phase 4b: decide on the predicates, not on the rendered text. The
         * value is bilingual now, and "匹配" is exactly !off && !climb && !split --
         * the same branch CS2U_BmodeActualName() takes. A string compare here would
         * silently break the row the first time a label is reworded. */
        bool same = (base == CS2U_BMODE_MULTI && CS2U_RecoilIsOn()
                     && !CS2U_RecoilIsClimb() && !CS2U_RecoilIsSplit())
                 || (base == CS2U_BMODE_TR40  && CS2U_RecoilIsClimb());
        if (same)
            Format(disp, sizeof(disp), "弹道模式 / Ballistics: %s（%s，切换 / cycle）",
                   baseName, scales);
        else
            Format(disp, sizeof(disp), "弹道模式 / Ballistics: %s（实际 now %s；%s，切换 / cycle）",
                   baseName, actualName, scales);
    }
    else if (StrEqual(id, "camratio"))
    {
        /* 1.0.56: the owner asked for exactly one row in his own vocabulary --
         * 弹道模式 / Ballistics, three positions (原版 / CS2 / 多人).  The old
         * 后坐结构 + 弹道模式(单人/TR-40) rows described the same knobs with a
         * second vocabulary and are gone from the page. */
        char gear[64];
        CS2U_RatioLabel(gear, sizeof(gear));
        Format(disp, sizeof(disp), "弹道模式 / Ballistics: %s", gear);
    }
    else if (StrEqual(id, "clientinfo"))
        strcopy(disp, sizeof(disp), "客户端片段 / Client pack: 装法 setup（聊天 / chat）");
    else if (StrEqual(id, "facts"))
        strcopy(disp, sizeof(disp), "实测数字 / Measured facts: 依据 evidence（聊天 / chat）");
    else if (StrEqual(id, "slide_tier"))
    {
        char tier[16];
        CS2U_SlideTier(tier, sizeof(tier));
        Format(disp, sizeof(disp), "滑行档位 / Slide tier: %s（切换 / cycle 0.20–0.50）", tier);
    }
    else if (StrEqual(id, "model"))
    {
        /* 1.0.46 (docs\65 §9): this row used to print a static legend -- "cs2 / cs1.6
         * （切换 / cycle，按 SteamID 记住）" -- so it could not answer "which model am
         * I on?".  Now the per-player choice is session-scoped and the persistent answer
         * is cs16movement_default_model, so the row shows BOTH: what this client runs,
         * and whether that is even in effect.  With client 0 (menudump) it shows the
         * server default, which is what every client gets on join. */
        int cur = (client > 0) ? CS2UE_ModelOf(client) : CS2U_CvInt("cs16movement_default_model");
        char mname[16];
        CS2UE_ModelName(cur, mname, sizeof(mname));
        if (!CS2UE_ModelAvailable())
            Format(disp, sizeof(disp), "移动模型 / Model: %s（未生效：移动源不是 cs1.6）/ inactive", mname);
        else if (client > 0)
            Format(disp, sizeof(disp), "移动模型 / Model: %s（切换 / cycle，仅本次会话）", mname);
        else
            Format(disp, sizeof(disp), "移动模型 / Model: %s（全员默认 / server default）", mname);
    }
    else if (StrEqual(id, "weapon_speeds"))
        strcopy(disp, sizeof(disp), "cs2 武器速度 / cs2 weapon speeds: 18（进入 / open）");
    else if (StrEqual(id, "cs16_weapons"))
        strcopy(disp, sizeof(disp), "cs1.6 武器速度 / cs1.6 weapon speeds: 18（进入 / open）");
    /* 1.0.47 (docs\65 section 3.3 class A): both rows say "chat" on the row itself,
     * so nobody clicks expecting the server to start doing it. */
    else if (StrEqual(id, "bhop_bind"))
        strcopy(disp, sizeof(disp), "滚轮连跳 / Wheel bhop: bind 命令（聊天 / chat）");
    else if (StrEqual(id, "cj_auto"))
        strcopy(disp, sizeof(disp), "自动 CJ / Auto CJ: 按键时序（聊天 / chat）");
    else if (StrEqual(id, "env_adapt"))
    {
        /* Live probe on the row itself: the admin should not have to open the
         * page to learn that this box is not the tick rate the values assume. */
        CS2U_EnvProbe();
        CS2U_EnvPlanBuild();
        int pending = CS2U_EnvPlanTotal();
        Format(disp, sizeof(disp), "环境适配 / Env: %.0f Hz ｜ %s ｜ %s（进入 / open）",
               g_fEnvHz + 0.5,
               g_bEnvDedicated ? "专用 dedicated" : "本机 listen",
               pending > 0 ? "待确认 pending" : "已对齐 ok");
    }
    else if (StrEqual(id, "client_detect"))
        strcopy(disp, sizeof(disp), "检测我的客户端 / Detect client (r_decals)");
    else if (StrEqual(id, "client_strict"))
        strcopy(disp, sizeof(disp), "诚实呈现：关贴花 / Decals off (0)");
    else if (StrEqual(id, "client_restore"))
        strcopy(disp, sizeof(disp), "恢复默认贴花 / Decals on (2048)");
    else if (StrEqual(id, "client_patch"))
        strcopy(disp, sizeof(disp), "检测客户端模块 / Detect cs2u_client（聊天）");
    else if (StrEqual(id, "client_note"))
        strcopy(disp, sizeof(disp), "说明 / Note: 无插件，服务器改不了");
    else if (StrEqual(id, "status_full"))
        strcopy(disp, sizeof(disp), "完整状态 / Full status（聊天 / chat）");
    else if (StrEqual(id, "status_plain"))
        strcopy(disp, sizeof(disp), "当前效果 / Plain summary（聊天 / chat）");
    else if (StrEqual(id, "auth_log"))
        strcopy(disp, sizeof(disp), "鉴权记录 / Auth log: 来源与名单 source & roster [ROOT]");
    else if (StrEqual(id, "diag_verify"))
        strcopy(disp, sizeof(disp), "重扫手感签名 / Rescan feel signature [ROOT]");
    else if (StrEqual(id, "diag_move"))
        strcopy(disp, sizeof(disp), "移动静态自检 / Movement self-test [ROOT]");
    else if (StrEqual(id, "diag_gamedata"))
        strcopy(disp, sizeof(disp), "检查 gamedata / Check gamedata [ROOT]");
    else if (StrEqual(id, "diag_client"))
        strcopy(disp, sizeof(disp), "检测客户端呈现 / Detect client [ROOT]");
    else if (StrEqual(id, "save"))
        strcopy(disp, sizeof(disp), "保存当前设置 / Save settings [ROOT]");
    else if (StrEqual(id, "reload"))
        strcopy(disp, sizeof(disp), "从磁盘重载 / Reload from disk [ROOT]");
    else if (StrEqual(id, "rollback"))
        strcopy(disp, sizeof(disp), "回滚上一稳定 / Roll back [ROOT]");
    else if (StrEqual(id, "path"))
        strcopy(disp, sizeof(disp), "配置路径 / Config path [ROOT]");
    else if (StrEqual(id, "menu_reset"))
        strcopy(disp, sizeof(disp), "恢复默认布局 / Reset menu layout [ROOT]");
    else
        return;

    Format(info, sizeof(info), "act:%s", id);
    CS2U_RowAdd(info, disp);
}

void CS2U_AddOrderRows(int client, int ctx)
{
    int lastGroup = -1;
    for (int i = 0; i < g_iOrderCount[ctx]; i++)
    {
        char key[CS2U_ITEM_KEY_LEN];
        strcopy(key, sizeof(key), g_sOrder[ctx][i]);
        if (!CS2U_KeyApplicable(client, ctx, key))
            continue;

        int group = CS2U_KeyGroup(ctx, key);
        int rowGroup = group;
        if (group != lastGroup)
        {
            /* 1.0.45 phase 4b: 48 was exactly one byte too small for the widest
             * bilingual header of that release (48 bytes of UTF-8, so strcopy
             * dropped the closing paren and the engine printed a truncated row;
             * measured on the bed with sm_cs2u_menudump, 2026-12-11).  1.0.51
             * shortened the visual header to "客户端呈现 / Client presentation"
             * (46 bytes), but the buffer stays at 64: the rule is "size for the
             * longest pair", not "size for today's longest pair".  Keep every
             * CS2U_GroupName() literal pair under this length. */
            char groupName[64];
            CS2U_GroupName(ctx, group, groupName, sizeof(groupName));
            CS2U_RowHeader(groupName);
            lastGroup = group;
        }

        int rowBefore = g_iRowCount;
        if (StrContains(key, "cvar:", false) == 0)
        {
            CS2U_RenderCvarRow(CS2U_ParamFind(key[5]));
        }
        else
        {
            char id[32];
            strcopy(id, sizeof(id), key[4]);
            CS2U_RenderActRow(id, client);
        }
        for (int r = rowBefore; r < g_iRowCount; r++)
            g_iRowGroup[r] = rowGroup;
    }
}

/* ---- root ---------------------------------------------------------------- */

void CS2U_RootTitle(char[] out, int maxlen)
{
    char feel[16], move[32], tracer[16];
    strcopy(feel, sizeof(feel), CS2U_CvBool("cs2feel_enable") ? "开 on" : "关 off");
    /* 1.0.45 (docs\56): the title reports the SOURCE, not an on/off bit. The preset
     * name is gone with the presets (docs\56 section 0 item 1); the row below the
     * title is what changes it. */
    int src = CS2U_CvInt("cs2u_movement_source");
    strcopy(move, sizeof(move),
            src == 2 ? "cs1.6" : (src == 0 ? "原版 vanilla" : "cs2"));
    strcopy(tracer, sizeof(tracer), CS2U_CvBool("cs2u_tracer_enable") ? "开 on" : "关 off");
    Format(out, maxlen,
           "CS2Unified v%s\n移动源 source: %s ｜ 手感 feel: %s ｜ 曳光 tracer: %s",
           CS2U_VERSION, move, feel, tracer);
}

void CS2U_MenuRoot(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;

    CS2U_RowReset();

    /* 1.0.45 (docs\56): the movement source is the first row of EVERY view -- it is
     * the one decision that changes what the whole server does, and the request was
     * explicit that pointing at it is the selection. */
    char srcDisp[96];
    CS2U_MovementSourceDisp(srcDisp, sizeof(srcDisp));
    CS2U_RowAdd("act:movementsource", srcDisp);

    bool root = g_iClientTier[client] >= CS2U_TIER_ROOT;
    bool adv = CS2U_Advanced(client);

    if (adv)
    {
        CS2U_RowAdd("nav:feel",    "手感 / Feel");
        CS2U_RowAdd("nav:move",    "移动 · cs2 模型 / Movement · cs2 model");
        CS2U_RowAdd("nav:cs16",    "CS 1.6 移动模型 / CS 1.6 Movement");
        /* 1.0.47 (docs\65 section 3.1): the vanilla page is gone.  Its three rows
         * were "switch the source" (row 1 of every view, still there), "pin
         * vanilla" (a second way to write the same managed cvar) and a paragraph of
         * explanation -- no capability of its own.  The slot now carries the
         * local-assists page, which is the one thing the menu could not say before:
         * which techniques need YOUR keys. */
        CS2U_RowAdd("nav:local",   "本地开挂 / Local assists");
        CS2U_RowAdd("nav:visual",  "视觉与准星 / Visual & Crosshair");
        CS2U_RowAdd("nav:status",  "状态与诊断 / Status & Diagnostics");
        if (g_bPermConfig)
            CS2U_RowAdd("nav:config", "配置与保存 / Config & Save [ROOT]");
        CS2U_RowAdd("adv.off", "退出高级模式 / Exit advanced");
    }
    else
    {
        if (g_bBasicVisible[CS2U_CTX_FEEL])
            CS2U_RowAdd("nav:feel",    "手感 / Feel");
        if (g_bBasicVisible[CS2U_CTX_MOVE])
            CS2U_RowAdd("nav:move",    "移动 · cs2 模型 / Movement · cs2 model");
        if (g_bBasicVisible[CS2U_CTX_CS16])
            CS2U_RowAdd("nav:cs16",    "CS 1.6 移动模型 / CS 1.6 Movement");
        /* 1.0.47 (docs\65 section 3.2): the slot-1 nav row used to read "vanilla";
         * it now reads "local" and still sits BELOW cs16, where the movement
         * choices end.  Visible in the basic view because every row on it is
         * something a player asks an admin for, not server tuning. */
        if (g_bBasicVisible[CS2U_CTX_LOCAL])
            CS2U_RowAdd("nav:local",   "本地开挂 / Local assists");
        if (g_bBasicVisible[CS2U_CTX_VISUAL])
            CS2U_RowAdd("nav:visual",  "视觉与准星 / Visual & Crosshair");
        if (g_bBasicVisible[CS2U_CTX_STATUS])
            CS2U_RowAdd("nav:status",  "状态 / Status");
        if (root)
            CS2U_RowAdd("adv.on", "高级模式 / Advanced mode [ROOT]");
    }

    if (g_iRowCount == 0)
        CS2U_RowAdd("pad", "(menu layout has no visible item)", ITEMDRAW_DISABLED);

    CS2U_PackPages();

    char base[160], title[192];
    CS2U_RootTitle(base, sizeof(base));
    if (adv)
        Format(title, sizeof(title), "%s\n高级视图", base);
    else
        strcopy(title, sizeof(title), base);

    Menu m = new Menu(MenuHandler_Root);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "root");
}

/* ---- local assists (1.0.47, docs\65 section 3) --------------------------- */

/* Slot 1 held "presets" until 1.0.45 and a "vanilla movement" page until 1.0.46.
 * The vanilla page had no capability of its own: its three rows were the movement
 * source (already row 1 of EVERY view), a second way to write that same managed
 * cvar, and a paragraph of prose -- so it was deleted with its subject, not kept as
 * a museum (docs\65 section 3.1).
 *
 * What the slot answers now is the one question the menu could not: WHICH parts of a
 * KZ run the server can carry, and which need the player's own keys.
 *
 * HARD BOUNDARY (docs\65 section 3.3 -- measured, not assumed): the server cannot
 * make a player jump OUT OF NOTHING.  TeleportEntity origin is erased in the same
 * frame; writing m_vecVelocity.vz is equally ineffective from PostThink and from
 * RunCmd; the only vertical write that lands is mv+0x48 inside the jump detour, and
 * that one requires the engine to be running its jump path for that very command.
 *
 * docs\66 §5.1 then measured the door that IS open: an IN_JUMP the server ORs into
 * the command is honoured by the engine, and the detour owns the impulse.  That is
 * what makes this page possible at all -- and it is why the page has no "fly" row.
 *
 * WHAT THE PAGE IS (docs\71, owner's words: "需要的可能只有按住跳跃键自动连跳、
 * 按住蹲键自动小跳，同时做成两种开关，全服的和个人的"): four switches, two features,
 * two scopes each.
 *
 *   个人 / Personal      cs16movement_bhop_hold      own IN_JUMP held at the landing
 *                        cs16movement_duck_pop_hold  own IN_DUCK held at the landing
 *   (hdr) ... + the two echo rows: the manual, client-only way to do the same thing
 *
 *   全服 / Server-wide   cs16movement_bhop_auto      every cs1.6 client, no key
 *                        cs16movement_duck_pop_auto  every cs1.6 client, no key
 *   (hdr) ... + the three 1.0.47 KZ switches (old impulse-onto-the-jump approach)
 *
 * The two groups are separate PAGES on purpose (CS2U_RowBreakAtGroup): a page half
 * of which says "changes everyone" must not be read as part of "changes me". */
void CS2U_MenuLocal(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;

    /* One refresh for the whole page -- CS2U_KeyApplicable reads the cached layer
     * state per row, same reason CS2U_MenuCs16 does it (a refresh per row would be
     * a ConVar sweep plus a MaxClients scan twelve times). */
    CS2U_LayersRefresh();
    bool live = CS2U_LayerIsLive(CS2U_LAYER_CS16);

    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_LOCAL);

    /* docs\71: the personal block and the server-wide block start on their own
     * pages.  Placed here (after the rows exist, before packing) because the break is
     * a property of THIS page's layout, not of the order table. */
    CS2U_RowBreakAtGroup(1);

    if (!live)
    {
        /* The three switches are cs16movement_* and CS2U_KeyApplicable already
         * dropped them; say WHY, with the same string sm_cs2u_status prints, so the
         * two surfaces cannot disagree (docs\49). */
        char line[192];
        CS2U_LayersLine(CS2U_LAYER_CS16, line, sizeof(line));
        CS2U_RowAdd("layer", line, ITEMDRAW_DISABLED);
        CS2U_RowAdd("hint", "服务端开关已收起：层不 live 时它们改的值没人读 / server rows hidden until the layer is live",
                    ITEMDRAW_DISABLED);
    }
    else
    {
        /* Class B1: the one KZ property that needs no switch.  Stated as a
         * measurement so nobody goes hunting for the knob that turns it on. */
        CS2U_RowAdd("local_land", "落地保速 / Landing: 零衰减（只显示 / display only）",
                    ITEMDRAW_DISABLED);
    }

    /* docs\71: the four assists above are implemented and compile-gated, but their
     * PHYSICS has not been measured on a bed yet (docs\71 §5.2).  Saying so costs one
     * row and prevents the "it's in the menu, so it must be verified" reading. */
    CS2U_RowAdd("local_unverified", "辅助真机 PASS；取消边沿 UNVERIFIED / assists PASS, cancel UNVERIFIED",
                ITEMDRAW_DISABLED);

    if (g_iRowCount == 0)
        CS2U_RowAdd("pad", "(no local assists)", ITEMDRAW_DISABLED);

    CS2U_PackPages();

    char title[224];
    strcopy(title, sizeof(title),
           "本地开挂 / Local assists\n个人＝按着自己那个键 · 全服＝所有人都生效 / personal key vs everyone");
    Menu m = new Menu(MenuHandler_Local);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "local");
}

/* ---- feel / move / visual / status / config pages ------------------------ */

/* ---- row-budget ruler (docs\64) -----------------------------------------
 * The panel clips its bottom rows and there is no way to ask it for its height,
 * so the budget has to be MEASURED.  Three shapes, one screenshot each:
 *   A) 1-line title + 9 numbered rows          -> shows the raw row capacity
 *   B) 1-line title + 7 rows + prev + next     -> the shape we would like
 *   C) 2-line title + 7 rows + prev + next     -> today's shape (what overflows)
 * Every row is numbered and also says what it IS, so a clipped screenshot still
 * tells us which row number was the last one fully drawn. */
void CS2U_MenuRuler(int client, int shape)
{
    if (!CS2U_MenuClientOk(client))
        return;

    Menu m = new Menu(MenuHandler_Ruler);
    SetMenuPagination(m, MENU_NO_PAGINATION);
    SetMenuExitButton(m, true);

    char label[96];
    if (shape >= 2)
        SetMenuTitle(m, "标尺 C / RULER C\n第 1/1 页");
    else if (shape == 1)
        SetMenuTitle(m, "标尺 B / RULER B  (1 行标题 + 7 行 + 翻页 2 行)");
    else
        SetMenuTitle(m, "标尺 A / RULER A  (1 行标题 + 9 行内容)");

    int rows = (shape == 0) ? 9 : 7;
    for (int i = 1; i <= rows; i++)
    {
        Format(label, sizeof(label), "行%d / row %d", i, i);
        m.AddItem("ruler", label);
    }
    if (shape >= 1)
    {
        m.AddItem("ruler", "上一页 / Prev (#8)");
        m.AddItem("ruler", "下一页 / Next (#9)");
    }
    m.Display(client, 30);
}

public int MenuHandler_Ruler(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    /* Re-open whatever row was pressed: the ruler is a measuring stick, and a
     * closed menu would hide the very clipping it exists to show. */
    if (action == MenuAction_Select)
        CS2U_MenuRuler(param1, (param2 >= 9) ? 0 : ((param2 >= 7) ? 1 : 1));
    return 0;
}

void CS2U_MenuFeel(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_FEEL);
    CS2U_PackPages();
    Menu m = new Menu(MenuHandler_Feel);
    CS2U_SetTitle(m, "手感 / Feel", page);
    CS2U_MenuEmit(client, m, page, "feel");
}

void CS2U_MenuMove(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_MOVE);
    CS2U_PackPages();
    Menu m = new Menu(MenuHandler_Move);
    CS2U_SetTitle(m, "移动与受伤 / Movement & Injury", page);
    CS2U_MenuEmit(client, m, page, "move");
}

/* 1.0.38: the CS 1.6 movement model owns a page.
 *
 * WHY A PAGE AND NOT A GROUP
 *   The two movement models are peers at runtime: cs2unified.sp dispatches each
 *   client's command to CS2UE_OnRunCmd or CS2UE_OnPlayerRunCmd, never both, so
 *   exactly one model writes per client per tick.  Grouping the second model
 *   under the first one's parameter list said "subsection", which is the wrong
 *   shape for a choice that replaces the whole movement path.
 *
 * WHY THE KNOBS COLLAPSE
 *   The shipped model is cs2 (cs16movement_enable 0), so on a fresh server all
 *   thirteen values below do nothing.  Rendering them anyway is the exact
 *   "switch on is not effect visible" trap docs\47 section 5 names: an admin
 *   turns a knob, sees no change, and concludes the plugin is broken.  When the
 *   cs16 layer is dead the page therefore shows the gate row plus ONE disabled
 *   line carrying the layer's own state and reason -- the same string
 *   sm_cs2u_status prints, so the two surfaces cannot disagree.
 *
 *   The gate row itself is never hidden: hiding it would make the page
 *   unreachable at exactly the moment it is needed (layer off).
 */
void CS2U_MenuCs16(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;

    /* Refreshed once for the whole page: CS2U_KeyApplicable reads the cached
     * layer state per row, and a refresh there would be a ConVar sweep plus a
     * MaxClients scan for every one of the thirteen knobs. */
    CS2U_LayersRefresh();
    bool live = CS2U_LayerIsLive(CS2U_LAYER_CS16);

    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_CS16);

    if (!live)
    {
        char line[192];
        CS2U_LayersLine(CS2U_LAYER_CS16, line, sizeof(line));
        CS2U_RowAdd("layer", line, ITEMDRAW_DISABLED);
        /* 1.0.46 (docs\65 §7): the fix is no longer on this page.  cs16movement_enable
         * stopped being a managed parameter -- 移动源 (root page, row 1) is the only
         * writer -- so the hint must name that control, in both languages, or the
         * reader hunts this page for a switch that is deliberately not here. */
        CS2U_RowAdd("hint", "先把根页「移动源」切到 cs1.6 / set Movement source to cs1.6",
                    ITEMDRAW_DISABLED);
    }

    if (g_iRowCount == 0)
        CS2U_RowAdd("pad", "(no cs1.6 items)", ITEMDRAW_DISABLED);

    CS2U_PackPages();

    char title[192];
    if (live)
        Format(title, sizeof(title), "CS 1.6 移动模型 / CS 1.6 Movement\n模型已启用，参数生效中");
    else
        /* 1.0.46 (docs\65 §7): the old second line said "原因见页内灰行" -- but the grey
         * line sits at the END of the order (last page), so page 1 of a 5-page menu
         * pointed at something four clicks away.  State the cause AND the fix here,
         * where the reader already is. */
        strcopy(title, sizeof(title),
               "CS 1.6 移动模型 / CS 1.6 Movement\n未启用：根页「移动源」→ cs1.6 / set source to cs1.6");

    Menu m = new Menu(MenuHandler_Cs16);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "cs16");
}

/* 1.0.11: per-weapon speed page.  Reached from the move page's
 * "详细移动数值" row; it is the only third-level page in the menu (root ->
 * 移动与受伤 -> 武器明细).  It is deliberately NOT a CS2U_CTX_* context: the
 * eight contexts are the menu.cfg-driveable pages, while this one is generated
 * from the weapon table and has no order of its own.  Clicking a row arms the
 * chat input (CS2U_WeaponBeginInput) instead of cycling a value, because 18
 * speeds cannot be expressed as a candidate list. */
void CS2U_MenuWeapon(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    if (g_iClientTier[client] < CS2U_TIER_ROOT)
    {
        CS2U_AuthRequire(client, CS2U_TIER_ROOT, "武器速度");
        CS2U_MenuMove(client, 0);
        return;
    }

    CS2U_RowReset();
    /* 1.0.50 (docs\65 §十): this page is bound to the cs2 table for good.  It used to
     * follow cs2u_movement_source, which hid the cs2 numbers entirely whenever cs1.6 was
     * selected. */
    CS2U_WeaponRefresh(CS2U_WPN_TBL_CS2);
    /* docs\56 phase 4c: 中文 / English on the header and on every one of the 18 rows.
     * The English half is g_sWpnLabelEn, index-aligned with g_sWpnLabel, so the pair
     * lives in one table instead of 18 literals here. Density note: each row keeps
     * two labels plus a number, and the engine clips over-long items mid-word
     * (docs\57 section 4 item 5), which is why the English names are one or two
     * words and the "why" stays in the page title. */
    /* 1.0.50a (docs\65 §十.3): a value above the ceiling looks "not applied" even
     * though the file says 1000, because CS2M_MoveEngineTarget() clamps it to
     * cs2movement_maxspeed.  Measured on the bed: maxspeed=320 there, so 250 -> 1000
     * still walks at 320.  The ceiling is printed in the title and an over-cap row
     * carries a trailing '!' so the number cannot be read as the live speed. */
    float capCs2 = CS2U_CvFloat("cs2movement_maxspeed");
    bool cs2Live = (CS2U_CvInt("cs2u_movement_source") != 2);
    CS2U_RowHeader("各武器移动速度（u/s，* 已改）/ Weapon speeds");
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        char info[CS2U_MENU_INFO_LEN], disp[CS2U_MENU_DISP_LEN], num[16];
        float speed = CS2U_WeaponSpeed(i, CS2U_WPN_TBL_CS2);
        CS2U_WeaponFormatSpeed(speed, num, sizeof(num));
        Format(info, sizeof(info), "wpn:%d", i);
        Format(disp, sizeof(disp), "%s / %s：%s%s%s", g_sWpnLabel[i], g_sWpnLabelEn[i], num,
               FloatAbs(speed - CS2U_WeaponDefault(i, CS2U_WPN_TBL_CS2)) > 0.0005 ? " *" : "",
               (capCs2 > 1.0 && speed > capCs2 + 0.5) ? "!" : "");
        CS2U_RowAdd(info, disp);
    }
    CS2U_RowHeader("恢复 / Restore");
    CS2U_RowAdd("wpn:reset", "恢复默认数值（立即写盘）/ Reset all, write now");

    CS2U_PackPages();

    char title[192];
    Format(title, sizeof(title),
           "cs2 武器速度 / cs2 weapon speeds\n%s ｜ 上限 %.0f（! = 超上限被夹）",
           cs2Live ? "生效：cs2" : "未生效：现在用 cs1.6", capCs2);
    Menu m = new Menu(MenuHandler_Weapon);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "weapons");
}

/* 1.0.50 (docs\65 §十): the cs1.6 per-weapon speed table, as its own page.
 *
 * The cs2 table has lived on the movement page since 1.0.11.  Until now the ONE page
 * showed whichever table matched cs2u_movement_source, which meant the other table was
 * unreachable exactly when you wanted to prepare it.  Two pages, each bound to one
 * file, and the movement source only decides which one RUNS:
 *
 *   cs2  page (marker wpn:) -> configs\cs2movement_weapons.cfg
 *   cs1.6 page (marker cw:) -> configs\cs16movement_weapons.cfg   <- this one
 *
 * The cs1.6 file is edited IN PLACE (CS2U_WeaponWriteCs16File), because it carries two
 * keys this menu does not manage (weapon_autoshotgun, weapon_grenade_launcher) and a
 * rewrite would silently drop them.
 *
 * Deliberately NOT collapsed when the cs16 layer is dead: the whole point is to tune
 * the table while the other model is running, and the values are kept either way.
 * The title says which table is being edited so it cannot be mistaken for the live one. */
void CS2U_MenuCs16Weapon(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    if (g_iClientTier[client] < CS2U_TIER_ROOT)
    {
        CS2U_AuthRequire(client, CS2U_TIER_ROOT, "cs1.6 武器速度");
        CS2U_MenuCs16(client, 0);
        return;
    }

    CS2U_RowReset();
    CS2U_WeaponRefresh(CS2U_WPN_TBL_CS16);
    /* The cs1.6 chain does NOT clamp to cs16movement_engine_cap -- that value is a
     * floor for m_flMaxspeed (`engineMax = max(cap, target)`), so a big table value
     * does survive; what caps it is the engine's own sv_maxspeed
     * (CheckParameters takes MIN(licence, sv_maxspeed)).  Printing which one binds
     * is the difference between "my edit was ignored" and "my edit is above the
     * engine's ceiling". */
    float capCs16 = CS2U_CvFloat("sv_maxspeed");
    bool cs16Live = (CS2U_CvInt("cs2u_movement_source") == 2);
    CS2U_RowHeader("cs1.6 各武器速度（u/s）/ cs1.6 weapon speeds");
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        char info[CS2U_MENU_INFO_LEN], disp[CS2U_MENU_DISP_LEN], num[16];
        float speed = CS2U_WeaponSpeed(i, CS2U_WPN_TBL_CS16);
        CS2U_WeaponFormatSpeed(speed, num, sizeof(num));
        Format(info, sizeof(info), "cw:%d", i);
        Format(disp, sizeof(disp), "%s / %s：%s%s%s", g_sWpnLabel[i], g_sWpnLabelEn[i], num,
               FloatAbs(speed - CS2U_WeaponDefault(i, CS2U_WPN_TBL_CS16)) > 0.0005 ? " *" : "",
               (capCs16 > 1.0 && speed > capCs16 + 0.5) ? "!" : "");
        CS2U_RowAdd(info, disp);
    }
    CS2U_RowHeader("恢复 / Restore");
    CS2U_RowAdd("cw:reset", "恢复 cs1.6 默认数值（立即写盘）/ Reset the cs1.6 table");

    CS2U_PackPages();

    char title[224];
    Format(title, sizeof(title),
           "cs1.6 武器速度 / cs1.6 weapon speeds\n%s ｜ 上限 %.0f（sv_maxspeed，! = 超上限）",
           cs16Live ? "生效：cs1.6" : "未生效：现在用 cs2", capCs16);
    Menu m = new Menu(MenuHandler_Cs16Weapon);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "cs16w");
}

public int MenuHandler_Cs16Weapon(Menu menu, MenuAction action, int client, int item)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    if (action != MenuAction_Select)
        return 0;

    if (!CS2U_MenuEnabled(client))
        return 0;
    if (!CS2U_AuthCheck(client, "select"))
        return 0;

    char info[CS2U_MENU_INFO_LEN];
    menu.GetItem(item, info, sizeof(info));
    CS2U_MenuSelectLog(client, "cs16w", info);

    if (CS2U_MenuPager(client, info))
        return 0;

    if (StrEqual(info, "back"))
    {
        CS2U_MenuCs16(client, 0);
        return 0;
    }

    char parts[3][CS2U_MENU_INFO_LEN];
    int n = ExplodeString(info, ":", parts, 3, sizeof(parts[]));
    int page = (n >= 3) ? StringToInt(parts[2]) : 0;

    if (n >= 2 && StrEqual(parts[0], "cw"))
    {
        if (StrEqual(parts[1], "reset"))
        {
            char msg[192];
            CS2U_WeaponResetAll(msg, sizeof(msg), CS2U_WPN_TBL_CS16);
            CS2U_Reply(client, "%s", msg);
            CS2U_ActionLog("weapon-speed reset table=cs16 by=%d", client);
            CS2U_MenuCs16Weapon(client, page);
        }
        else
        {
            /* The value arrives on the next chat line; the page is reopened by
             * CS2U_WeaponHandleInput once it is applied. */
            CS2U_WeaponBeginInput(client, StringToInt(parts[1]), CS2U_WPN_TBL_CS16);
        }
    }
    return 0;
}

/* 1.0.12: environment adaptation page.  Reached from the move page's
 * "环境适配" row; like the weapon table it is NOT a CS2U_CTX_* context (the
 * eight contexts are the menu.cfg-driveable pages, this one has no order).
 *
 * Shape: three read-only rows (host / profile) then the three actions.  The
 * apply row is deliberately always visible: an admin who clicks it before
 * previewing gets a refusal that says how, which is friendlier than a row that
 * appears out of nowhere. */
void CS2U_MenuEnv(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    if (g_iClientTier[client] < CS2U_TIER_ROOT)
    {
        CS2U_AuthRequire(client, CS2U_TIER_ROOT, "环境适配");
        CS2U_MenuMove(client, 0);
        return;
    }

    CS2U_EnvProbe();
    CS2U_EnvPlanBuild();

    CS2U_RowReset();

    char disp[CS2U_MENU_DISP_LEN], line[96];
    /* docs\56 phase 4c: this page was the last all-Chinese one an operator reaches from
     * the move page. The two disabled rows come from cs2u_env.sp (bilingual there, so
     * the chat copy of the same lines cannot disagree); the six labels below are the
     * page's own. Percent signs and numbers are lifted out of the prose where possible
     * -- these rows are the widest on the page and the engine clips mid-word. */
    CS2U_RowHeader("本机环境（只读）/ This machine (read-only)");
    CS2U_EnvHostLine(line, sizeof(line));
    CS2U_RowAdd("env.info.host", line, ITEMDRAW_DISABLED);
    CS2U_EnvProfileLine(line, sizeof(line));
    CS2U_RowAdd("env.info.profile", line, ITEMDRAW_DISABLED);

    CS2U_RowAdd("env.detail", "查看完整探测 / Full probe（聊天 / chat）");

    int total = CS2U_EnvPlanTotal();
    if (total == 0)
        strcopy(disp, sizeof(disp), "预览适配 / Preview：无需改动 / nothing to change");
    else
        Format(disp, sizeof(disp), "预览适配 / Preview：%d 项（旧→新 / old→new）", total);
    CS2U_RowAdd("env.preview", disp);

    Format(disp, sizeof(disp), "确认应用 / Apply：%d 项（须先预览 / preview first）", total);
    CS2U_RowAdd("env.apply", disp);

    if (g_bEnvUndoValid)
        Format(disp, sizeof(disp), "撤销上次适配 / Undo：%d 项",
               g_iEnvUndoItems + (g_bEnvUndoProfile ? 1 : 0));
    else
        strcopy(disp, sizeof(disp), "撤销上次适配 / Undo：无快照 / none");
    CS2U_RowAdd("env.undo", disp);

    CS2U_PackPages();

    char title[256];
    Format(title, sizeof(title), "环境适配 / This machine\n%s ｜ %s",
           g_sEnvBandName, g_bEnvPersist ? "已存适配" : "未适配");
    /* Feedback inside the panel: every action used to answer in chat only, and
     * the page re-renders identically, which read as "nothing happens". */
    if (client > 0 && g_sEnvLastMsg[client][0] != '\0')
    {
        char withNote[256];
        Format(withNote, sizeof(withNote), "%s\n上次：%s", title, g_sEnvLastMsg[client]);
        strcopy(title, sizeof(title), withNote);
    }
    Menu m = new Menu(MenuHandler_Env);
    CS2U_SetTitle(m, title, page);
    CS2U_MenuEmit(client, m, page, "env");
}

void CS2U_MenuVisual(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_VISUAL);
    CS2U_PackPages();
    Menu m = new Menu(MenuHandler_Visual);
    CS2U_SetTitle(m, "视觉与准星 / Visual & Crosshair", page);
    CS2U_MenuEmit(client, m, page, "visual");
}
void CS2U_MenuStatus(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_STATUS);
    CS2U_PackPages();
    Menu m = new Menu(MenuHandler_Status);
    CS2U_SetTitle(m, "状态 / Status", page);
    CS2U_MenuEmit(client, m, page, "status");
}

void CS2U_MenuConfig(int client, int page)
{
    if (!CS2U_MenuClientOk(client))
        return;
    if (!CS2U_Advanced(client) || !g_bPermConfig)
    {
        CS2U_AuthRequire(client, CS2U_TIER_ROOT, "配置管理");
        CS2U_MenuRoot(client, 0);
        return;
    }
    CS2U_RowReset();
    CS2U_AddOrderRows(client, CS2U_CTX_CONFIG);
    if (g_iRowCount == 0)
        CS2U_RowAdd("pad", "(no config action)", ITEMDRAW_DISABLED);
    CS2U_PackPages();
    Menu m = new Menu(MenuHandler_Config);
    CS2U_SetTitle(m, "配置与保存 / Config & Save", page);
    CS2U_MenuEmit(client, m, page, "config");
}

/* ---- telemetry / auth helpers -------------------------------------------- */

void CS2U_MenuSelectLog(int client, const char[] ctx, const char[] info)
{
    if (!g_bMenuTelemetry)
        return;
    char steam[CS2U_AUTH_ID_LEN];
    steam[0] = '\0';
    GetClientAuthId(client, AuthId_Steam2, steam, sizeof(steam), false);
    CS2U_Log("MENU-SELECT client=%d steamid=%s tier=%d ctx=%s info=%s",
             client, steam, g_iClientTier[client], ctx, info);
}

/* ---- parameter cycle ----------------------------------------------------- */

/* docs\71: one reply line per click on the four assist switches.
 *
 * Why not in the row: a row is capped at 66 columns (CS2U_ROW_COLS_MAX) and these
 * four rows are already 55-62 wide, so the sentence that actually matters -- "who
 * does this apply to, and what does it need" -- has nowhere to go on the row.  The
 * click is where the person is looking, and the generic reply ("OK: cvar = 1,
 * persisted") is a cvar name, which teaches nobody anything about the two scopes
 * this page exists to separate. */
void CS2U_AssistHint(int client, const char[] cvar, bool on)
{
    bool personal = StrEqual(cvar, "cs16movement_bhop_hold")
                 || StrEqual(cvar, "cs16movement_duck_pop_hold");
    bool bhop     = StrEqual(cvar, "cs16movement_bhop_hold")
                 || StrEqual(cvar, "cs16movement_bhop_auto");
    bool assist   = personal
                 || StrEqual(cvar, "cs16movement_bhop_auto")
                 || StrEqual(cvar, "cs16movement_duck_pop_auto");
    if (!assist)
        return;

    if (!on)
    {
        CS2U_Reply(client, personal
            ? "已关：这一条只影响你自己，现在不再补。"
            : "已关：所有人都不再被补。");
        return;
    }

    /* docs\71 §5.4: BOTH scopes now stop on release -- the owner's correction
     * ("不应该是判定玩家什么时候松开跳跃键吗").  What differs is who the row is for,
     * not what the key does: 个人 = 你自己那条, 全服 = 全场都生效. */
    if (personal)
        CS2U_Reply(client, bhop
            ? "个人：你自己按着跳跃、落地那一拍才补；松开就停，别人不受影响。"
            : "个人：你自己按着蹲、落地那一拍才补；松开就停，别人不受影响。");
    else
        CS2U_Reply(client, bhop
            ? "全服：所有 cs1.6 客户端都能用，但同样要按着跳跃；松开就停。"
            : "全服：所有 cs1.6 客户端都能用，但同样要按着蹲；松开就停。");

    /* The two pop rows also need the pop itself (cs1.6 page).  Say it here rather
     * than letting the row be on and silent -- that exact silence cost a round trip
     * on 2026-12-12 (docs\66 §5.11). */
    if (!bhop && !CS2U_CvBool("cs16movement_duck_pop"))
        CS2U_Reply(client, "注意：小跳（cs16movement_duck_pop）还是关的，这两条现在不会有动作。");
}

void CS2U_ApplyParamCycle(int client, int idx)
{
    if (!CS2U_AuthCheck(client, "cycle"))
        return;
    if (!CS2U_ParamCanEdit(client, idx))
    {
        CS2U_Reply(client, "权限不足 / Access denied — 该参数需要 ROOT。");
        return;
    }
    if (g_iParamCandCount[idx] <= 0)
    {
        /* Never silent: an empty list used to look like a dead menu row. */
        CS2U_Reply(client, "%s 没有可选档位（不是开关型参数）/ no candidates for this row", g_sParamCvar[idx]);
        return;
    }

    int cur = -1;
    for (int c = 0; c < g_iParamCandCount[idx]; c++)
    {
        if (CS2U_ParamCandidateIsCurrent(idx, c))
        {
            cur = c;
            break;
        }
    }
    int next = (cur + 1) % g_iParamCandCount[idx];
    /* Current value not in the candidate list (e.g. a preset value added later or a
     * hand-written sm_cs2u_set): jump to the next candidate ABOVE it instead of
     * always snapping to the first one.  Falls back to candidate 0 at the top. */
    if (cur < 0 && g_iParamType[idx] == PARAM_TYPE_FLOAT)
    {
        char curS[32];
        CS2U_ParamCurrent(idx, curS, sizeof(curS));
        float curV = StringToFloat(curS);
        for (int c = 0; c < g_iParamCandCount[idx]; c++)
        {
            if (StringToFloat(g_sParamCand[idx][c]) > curV + 0.0006)
            {
                next = c;
                break;
            }
        }
    }

    if (g_bMenuConfirmDestructive && g_iParamAccess[idx] == PARAM_ACCESS_ROOT)
    {
        float now = GetGameTime();
        if (g_iConfirmIdx[client] != idx || now - g_fConfirmAt[client] > 5.0)
        {
            g_iConfirmIdx[client] = idx;
            g_fConfirmAt[client] = now;
            CS2U_Reply(client, "ROOT 参数：再次点击同一项确认修改 %s → %s。",
                       g_sParamCvar[idx], g_sParamCand[idx][next]);
            return;
        }
        g_iConfirmIdx[client] = -1;
    }

    char err[160], value[24], persistMsg[256];
    strcopy(value, sizeof(value), g_sParamCand[idx][next]);
    if (!CS2U_ParamSet(idx, value, err, sizeof(err)))
    {
        CS2U_Reply(client, "Rejected: %s", err);
        return;
    }

    if (CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
        CS2U_Reply(client, "OK: %s = %s (persisted)", g_sParamCvar[idx], value);
    else
        CS2U_Reply(client, "OK: %s = %s, but persistence failed: %s",
                   g_sParamCvar[idx], value, persistMsg);

    CS2U_AssistHint(client, g_sParamCvar[idx], StrEqual(value, "1"));

    CS2U_ActionLog("menu-set cvar=%s value=%s by=%d", g_sParamCvar[idx], value, client);
    CS2U_ReconcileMovement();
}

/* ---- actions ------------------------------------------------------------- */

void CS2U_ActionRecoil(int client)
{
    bool split = CS2U_RecoilIsSplit();
    bool climb = CS2U_RecoilIsClimb();
    bool targetSplit = (!split && !climb);   /* matched -> split; split/climb -> matched */
    char msg[256], ratio[32];
    bool ok = CS2U_ApplyRecoil(targetSplit, msg, sizeof(msg));
    CS2U_Reply(client, "%s %s", ok ? "OK:" : "注意:", msg);

    /* The structure row is a manual override.  Once it moves the seven cvars,
     * cs2u_bmode must not keep claiming single/climb: otherwise the bmode row
     * and the structure row disagree after this click. */
    char err[64], persistMsg[128];
    if (!CS2U_ParamSetValue("cs2u_bmode", "0", err, sizeof(err)))
        CS2U_Reply(client, "模式基值未重置：%s", err);
    else
    {
        if (!CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
            CS2U_Reply(client, "模式基值已回自动，但保存失败：%s", persistMsg);
    }

    if (climb)
        CS2U_Reply(client, "已退出爬升，回到匹配（相机 = 弹道，贴花不再说谎）。");
    else if (targetSplit)
    {
        CS2U_RecoilRatio(ratio, sizeof(ratio));
        CS2U_Reply(client, "分离已应用：相机与弹道差 %s 倍表值，客户端预测弹孔会画在相机方向。", ratio);
        CS2U_Reply(client, "要看不到那排错孔：客户端控制台 r_decals 0（或 exec cs2u_client 后 cs2u_client_on），然后重进地图。");
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 2);
        else
            CS2U_Reply(client, "无客户端连接，跳过 cvar 查询 / no client to query");
    }
    else
        CS2U_Reply(client, "回到匹配（相机 = 弹道）；客户端贴花可以恢复 r_decals 2048。");
    CS2U_ActionLog("menu-recoil split=%d climb_exit=%d by=%d", targetSplit, climb, client);
}

void CS2U_ActionBmode(int client)
{
    int base = CS2U_BmodeBase();
    int next = (base + 1) % 3;
    char err[64], msg[192], req[192], scales[64];
    if (!CS2U_ParamSetValue("cs2u_bmode", next == 0 ? "0" : (next == 1 ? "1" : "2"),
                            err, sizeof(err)))
    {
        CS2U_Reply(client, "切换失败：%s", err);
        return;
    }

    int u = 0;
    int eff = CS2U_BmodeEffective(u);
    bool ok = CS2U_BmodeApply(eff, msg, sizeof(msg));
    CS2U_Reply(client, "%s %s", ok ? "OK:" : "注意:", msg);
    CS2U_BmodeRequirements(eff, req, sizeof(req));
    CS2U_Reply(client, "%s", req);
    CS2U_BmodeScales(scales, sizeof(scales));
    CS2U_Reply(client, "服务器结构：%s", scales);
    if (CS2U_ClientLive(client))
        QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 3);
    else
        CS2U_Reply(client, "无客户端连接，跳过贴花查询 / no client to query");
    CS2U_ActionLog("menu-bmode base=%d effective=%d by=%d", next, eff, client);
}

/* 1.0.46 (docs\65 §8): QueryClientConVar and ClientCommand both raise
 * "Client index 0 is invalid" for the server console.  The action rows are reachable
 * from RCON now (sm_cs2u_menusel drives CS2U_DispatchAct), and the sweep found six
 * places that called them without a client guard -- each one threw and cut its own
 * function short, so the row looked half-executed.  A menu click always has a client;
 * this keeps the console path from throwing. */
bool CS2U_ClientLive(int client)
{
    return (client > 0 && client <= MaxClients && IsClientInGame(client));
}

void CS2U_ActionMovementSource(int client)
{
    int next = ((g_cvUMovementSource != null ? GetConVarInt(g_cvUMovementSource) : 1) + 1) % 3;
    char err[64];
    if (!CS2U_ParamSetValue("cs2u_movement_source",
                            next == 0 ? "0" : (next == 1 ? "1" : "2"), err, sizeof(err)))
    {
        CS2U_Reply(client, "切换失败 / switch failed: %s", err);
        return;
    }
    CS2U_ApplyMovementSource(next);
    CS2U_Reply(client, "移动源 / movement source = %s",
               next == 0 ? "原版 vanilla (engine default)"
                         : (next == 1 ? "cs2" : "cs1.6 (default model forced to 2)"));
    CS2U_ActionLog("menu-movement-source value=%d by=%d", next, client);
}

/* docs\65 section 3.3 class A: the wheel-bhop binding.  This is a TEXT PANEL, not an
 * actuator -- the server cannot press a key for anyone (see CS2U_MenuLocal).  It
 * echoes the two lines the player pastes into their own console, which is the whole
 * supported mechanism today; a client DLL that injects the key is a different
 * project (the retired cs2feel_aimsync module was the precedent for that class,
 * and 1.0.51 moved the whole client half back to stock cvars -- docs\69). */
void CS2U_ActionBhopBind(int client)
{
    CS2U_Reply(client, "滚轮连跳 / Wheel bhop —— 在你自己客户端控制台执行（服务器不代按 jump）：");
    CS2U_Reply(client, "bind \"MWHEELUP\" \"+jump\"");
    CS2U_Reply(client, "bind \"MWHEELDOWN\" \"+jump\"");
    CS2U_Reply(client, "只有落地那一拍真的按下 IN_JUMP，跳跃绕道才会写 mv+0x48（docs\\65 §3.3）。");
    CS2U_ActionLog("menu-bhop-bind by=%d", client);
}

/* docs\65 section 3.3 class A: the auto-CJ row.  Same honesty rule as the bind row:
 * the sequence is what the PLAYER does, and the AHK line is a local testing aid, not
 * a server feature.  Wording follows docs\62: CJ = duck pop -> air strafe -> land ->
 * bhop, and the pop is the RELEASE of a half duck, not a crouch in the air. */
void CS2U_ActionCjAuto(int client)
{
    CS2U_Reply(client, "自动 CJ / Auto count-jump —— 时序全靠客户端按键，服务器只能算它带来的结果：");
    CS2U_Reply(client, "半蹲（Ctrl 按住到没蹲满）→ 松开（这一拍抬升）→ 立刻跳 → 空中 strafe → 落地再跳。");
    CS2U_Reply(client, "AHK 参考: Loop { Send \"{Ctrl down}\" Sleep 80 Send \"{Ctrl up}\" Sleep 20 Send \"{Space}\" }");
    CS2U_Reply(client, "先在本机测试再用；这不是服务器功能，也不会被服务器记住。");
    CS2U_ActionLog("menu-cj-auto by=%d", client);
}

/* 1.0.20 step 4: cycle the caller's movement model.  Persisted per SteamID
 * (CS2UE_ModelSwitch), so the next connection starts on the same model. */
void CS2U_ActionModel(int client)
{
    if (client <= 0 || client > MaxClients || !IsClientInGame(client))
        return;

    /* 1.0.41: the model enum lives in the movement package; ask, do not read. */
    int current = CS2UE_ModelOf(client);
    int next;
    if (current == CS16_MODEL_BASELINE)
        next = CS16_MODEL_CS2;
    else if (current == CS16_MODEL_CS2)
        next = CS16_MODEL_CS16;
    else
        next = CS16_MODEL_BASELINE;

    if (next == CS16_MODEL_CS16 && !CS2UE_ModelAvailable())
    {
        /* 1.0.46 (docs\65 §7): naming the cvar sent the operator to sm_cs2u_set for
         * something that is not a managed parameter any more.  Name the ONE switch. */
        CS2U_Reply(client, "cs1.6 模型不可用：先把根页「移动源」切到 cs1.6（或 sm_cs2u_set cs2u_movement_source 2）");
        return;
    }

    if (!CS2UE_ModelSwitch(client, next, true))
    {
        CS2U_Reply(client, "切换失败，已回退原生移动");
        return;
    }

    char name[16];
    CS2UE_ModelName(next, name, sizeof(name));
    /* 1.0.46 (docs\65 §9): a switch is session-scoped -- models.cfg is not written any
     * more, so "what the server says" cannot drift from "what is stored".  The reply
     * has to say that, or the next reconnect looks like a bug. */
    CS2U_Reply(client, "移动模型：%s（仅本次会话，重连后回到服务器默认 / session only: %s）",
               name, CS2U_CvInt("cs16movement_default_model") == 2 ? "cs1.6"
                  : (CS2U_CvInt("cs16movement_default_model") == 1 ? "cs2" : "baseline"));
    CS2U_ActionLog("menu-model next=%s by=%d", name, client);
}

void CS2U_ActionSlideTier(int client)
{
    char tiers[5][8] = { "0.20", "0.35", "0.40", "0.45", "0.50" };
    int idxTime = CS2U_ParamFind("cs2movement_crouch_slide_time");    int idxSlide = CS2U_ParamFind("cs2movement_crouch_slide");
    if (idxTime < 0 || idxSlide < 0)
    {
        CS2U_Reply(client, "设置失败：滑行参数不在受管参数表中");
        return;
    }
    if (!CS2U_ParamCanEdit(client, idxTime))
    {
        CS2U_Reply(client, "权限不足 / Access denied — 滑行档位需要 ADMIN。");
        return;
    }

    char cur[32];
    CS2U_ParamCurrent(idxTime, cur, sizeof(cur));
    int next = 0;
    for (int i = 0; i < 5; i++)
    {
        if (FloatAbs(StringToFloat(cur) - StringToFloat(tiers[i])) < 0.001)
        {
            next = (i + 1) % 5;
            break;
        }
    }

    char err[160], persistMsg[256];
    CS2U_ParamSet(idxSlide, "1", err, sizeof(err));
    if (!CS2U_ParamSet(idxTime, tiers[next], err, sizeof(err)))
    {
        CS2U_Reply(client, "设置失败：%s", err);
        return;
    }
    if (CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
        CS2U_Reply(client, "蹲下滑行：%s s（已开启并保存）", tiers[next]);
    else
        CS2U_Reply(client, "已切换为 %s s，但保存失败：%s", tiers[next], persistMsg);

    CS2U_ActionLog("easy-slide-tier value=%s by=%d", tiers[next], client);
    CS2U_ReconcileMovement();
}

void CS2U_ActionConfig(int client, const char[] id)
{
    if (!CS2U_AuthRequire(client, CS2U_TIER_ROOT, "配置管理"))
        return;
    char msg[256];
    if (StrEqual(id, "save"))
    {
        /* 1.0.45 (docs\56 phase 2b-2): one save target. "save_custom" wrote a DIY
         * preset and its row is gone with the presets. */
        if (CS2U_ConfigSave(client, msg, sizeof(msg)))
            CS2U_Reply(client, "%s", msg);
        else
            CS2U_Reply(client, "Save failed: %s", msg);
    }
    else if (StrEqual(id, "reload"))
    {
        bool okCfg = CS2U_ConfigReload(msg, sizeof(msg));
        CS2U_Reply(client, "%s", msg);
        bool okMenu = CS2U_MenuCfgReload(msg, sizeof(msg));
        CS2U_Reply(client, "%s%s", okCfg && okMenu ? "OK: " : "注意: ", msg);
    }
    else if (StrEqual(id, "rollback"))
    {
        if (CS2U_Rollback(msg, sizeof(msg)))
            CS2U_Reply(client, "%s", msg);
        else
            CS2U_Reply(client, "Rollback failed: %s", msg);
    }
    else if (StrEqual(id, "path"))
    {
        char path[PLATFORM_MAX_PATH];
        CS2U_ConfigPath(path, sizeof(path));
        CS2U_Reply(client, "Config: %s (%s)", path, FileExists(path) ? "present" : "missing");
        CS2U_MenuCfgPath(path, sizeof(path));
        CS2U_Reply(client, "Menu: %s (%s)", path, FileExists(path) ? "present" : "missing");
    }
    else if (StrEqual(id, "menu_reset"))
    {
        char path[PLATFORM_MAX_PATH], bak[PLATFORM_MAX_PATH];
        CS2U_MenuCfgPath(path, sizeof(path));
        Format(bak, sizeof(bak), "%s.bak", path);
        if (FileExists(path))
        {
            DeleteFile(bak);
            RenameFile(bak, path);
        }
        CS2U_MenuCfgReload(msg, sizeof(msg));
        CS2U_Reply(client, "已恢复默认菜单布局；%s", msg);
    }
}

void CS2U_ActionStatus(int client, const char[] id)
{
    if (StrContains(id, "diag_", false) == 0 || StrEqual(id, "auth_log"))
    {
        if (!CS2U_AuthRequire(client, CS2U_TIER_ROOT, "诊断"))
            return;
    }
    if (StrEqual(id, "status_full"))
        CS2U_PrintStatus(client);
    else if (StrEqual(id, "status_plain"))
        CS2U_PrintSimpleStatus(client);
    else if (StrEqual(id, "auth_log"))
    {
        CS2U_Reply(client, "鉴权：source=%s tier=%d；名单 steamids=%d groups=%d strict=%d",
                   g_sClientAuthSource[client], g_iClientTier[client],
                   g_iAuthSteamCount, g_iAuthGroupCount, g_bAuthStrict ? 1 : 0);
        CS2U_Reply(client, "日志标签：AUTH-OK / AUTH-DENIED / AUTH-CONFLICT / MENU-CONFIG-FALLBACK");
    }
    else if (StrEqual(id, "diag_verify"))
    {
        /* The guard lives in the feel package now: re-run it there, then ask the
         * link for its three answers (docs\54 stage D step 6). */
        CS2FE_VerifySignatures();
        char sigErr[192];
        CS2FE_SigError(sigErr, sizeof(sigErr));
        CS2U_Reply(client, "Feel signature guard re-run: ready=%d offset=%d error=%s",
                   CS2FE_SignaturesValid() ? 1 : 0, CS2FE_SigOffset(),
                   sigErr[0] ? sigErr : "(none)");
    }
    else if (StrEqual(id, "diag_move"))
    {
        CS2UE_Cmd_SelfTest(client, 0);
        CS2U_Reply(client, "Movement self-test output is in the server console.");
    }
    else if (StrEqual(id, "diag_gamedata"))
    {
        char path[PLATFORM_MAX_PATH];
        BuildPath(Path_SM, path, sizeof(path), "gamedata/l4d2_cs2feel.txt");
        CS2U_Reply(client, "l4d2_cs2feel.txt: %s", FileExists(path) ? "present" : "MISSING");
        BuildPath(Path_SM, path, sizeof(path), "gamedata/cs2movement.txt");
        CS2U_Reply(client, "cs2movement.txt: %s", FileExists(path) ? "present" : "MISSING");
    }
    else if (StrEqual(id, "diag_client"))
    {
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 1);
        else
            CS2U_Reply(client, "无客户端连接：检测客户端呈现需要一名玩家在游戏里 / needs a player");
    }
}

/* 1.0.51 (docs\69): the page used to guide a Left4Neko cvar the server could
 * address with ClientCommand.  There is no such cvar any more, and the honest
 * replacement (r_decals) is a STOCK engine cvar that the server still cannot
 * write -- so these rows are TEXT PANELS, exactly like act:bhop_bind on the
 * local-assists page (docs\65 §3.3).  They print what the player pastes; the
 * only server-side action is the read-only probe of what he actually has. */
void CS2U_ActionClient(int client, const char[] id)
{
    if (StrEqual(id, "client_detect"))
    {
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 1);
        else
            CS2U_Reply(client, "无客户端连接：检测客户端呈现需要一名玩家在游戏里 / needs a player");
    }
    else if (StrEqual(id, "client_strict"))
    {
        CS2U_Reply(client, "在你自己的客户端控制台执行（服务器改不了客户端 cvar）：");
        CS2U_Reply(client, "  r_decals 0");
        CS2U_Reply(client, "效果：贴花池 0 ⇒ 不产生弹孔，也不产生血迹；分离结构下墙上看不到\"错孔\"。");
        CS2U_Reply(client, "引擎按进图时的值分配贴花池 ⇒ 改完请重进地图。装了 client\\cs2u_client.cfg 的敲 cs2u_client_on 即可。");
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 1);
    }
    else if (StrEqual(id, "client_restore"))
    {
        CS2U_Reply(client, "在你自己的客户端控制台执行：");
        CS2U_Reply(client, "  r_decals 2048");
        CS2U_Reply(client, "匹配结构（相机 = 弹道）下贴花是诚实的，恢复它们能看到弹着点。");
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 1);
    }
    else if (StrEqual(id, "client_patch"))
    {
        if (CS2U_ClientLive(client))
            QueryClientConVar(client, "cs2u_client", OnClientPatchQuery, 1);
        else
            CS2U_Reply(client, "无客户端连接：检测客户端模块需要一名玩家在游戏里 / needs a player");
    }
    else if (StrEqual(id, "client_note"))
    {
        CS2U_Reply(client, "客户端半边从 1.0.51 起不需要任何插件（Left4Neko 档已移出本包，docs\\69）。");
        CS2U_Reply(client, "唯一可用开关是引擎自带的 r_decals（无 flags，随时可设）；r_drawdecals 有 FCVAR_CHEAT，普通服设不动。");
        CS2U_Reply(client, "服务器只读查询 r_decals：子弹/命中/伤害与客户端设置完全无关。");
    }
}

/* ---- act: dispatcher (1.0.46, docs\65 §8) --------------------------------
 *
 * Why this is its own function instead of an if/else chain inside the select
 * handler: the chain used to end with NOTHING, and the caller decided "was this
 * handled?" from the PREFIX -- `routed = info starts with cyc: or act:`.  So a row
 * whose id had no branch was treated as routed and produced neither an action nor a
 * log line: indistinguishable from a working row.  The owner's question ("does every
 * row actually do something?") could not be answered from the server at all.
 *
 * Now the chain returns an explicit tri-state, the caller logs CS2U_ACT_NONE, and
 * `sm_cs2u_menusel` (RCON, no client needed) drives this same function -- the trick
 * CS2U_EnvAction already uses (docs\65 §八 evidence run).
 *
 *   CS2U_ACT_NONE      no branch matched -> caller must LOG it
 *   CS2U_ACT_DONE      action ran; caller re-renders the current page
 *   CS2U_ACT_SWITCHED  action opened ANOTHER page; caller must not re-render this one
 */
/* The three states live in cs2u_shared.sp: cs2u_env.sp is included BEFORE this file
 * (sm_cs2u_menusel drives this same dispatcher), and a #define cannot be referenced
 * before its definition the way a function can. */
int CS2U_DispatchAct(int client, const char[] id)
{
    if (StrEqual(id, "movementsource"))     { CS2U_ActionMovementSource(client); return CS2U_ACT_DONE; }
    if (StrEqual(id, "bhop_bind"))          { CS2U_ActionBhopBind(client);        return CS2U_ACT_DONE; }
    if (StrEqual(id, "cj_auto"))            { CS2U_ActionCjAuto(client);          return CS2U_ACT_DONE; }
    if (StrEqual(id, "recoil"))             { CS2U_ActionRecoil(client);          return CS2U_ACT_DONE; }
    if (StrEqual(id, "camratio"))           { CS2U_ActionRatio(client);           return CS2U_ACT_DONE; }
    if (StrEqual(id, "bmode"))              { CS2U_ActionBmode(client);           return CS2U_ACT_DONE; }
    if (StrEqual(id, "slide_tier"))         { CS2U_ActionSlideTier(client);       return CS2U_ACT_DONE; }
    if (StrEqual(id, "model"))              { CS2U_ActionModel(client);           return CS2U_ACT_DONE; }
    if (StrEqual(id, "weapon_speeds"))      { CS2U_MenuWeapon(client, 0);         return CS2U_ACT_SWITCHED; }
    if (StrEqual(id, "cs16_weapons"))       { CS2U_MenuCs16Weapon(client, 0);     return CS2U_ACT_SWITCHED; }
    if (StrEqual(id, "env_adapt"))          { CS2U_MenuEnv(client, 0);            return CS2U_ACT_SWITCHED; }
    if (StrContains(id, "client_", false) == 0)  { CS2U_ActionClient(client, id); return CS2U_ACT_DONE; }
    if (StrContains(id, "diag_", false) == 0 || StrEqual(id, "auth_log")
     || StrContains(id, "status_", false) == 0)  { CS2U_ActionStatus(client, id); return CS2U_ACT_DONE; }
    if (StrContains(id, "save", false) == 0 || StrEqual(id, "reload")
     || StrEqual(id, "rollback") || StrEqual(id, "path")
     || StrEqual(id, "menu_reset"))              { CS2U_ActionConfig(client, id); return CS2U_ACT_DONE; }
    if (StrEqual(id, "clientinfo"))
    {
        CS2U_Reply(client, "客户端组件 = client_src\\cs2u_client 编出的 cs2u_client.dll（约 220 KB）+ 外部注入器 cs2u_launch.exe，放在游戏目录之外（例如 <CLIENT_DIR>）。");
        CS2U_Reply(client, "它把\"预测开火\"用的 punch 乘 (1 + ratio)，弹孔才会跟着弹道走；ratio = 0（原版 / 多人档）时它直接返回原值，与不装完全等价。");
        CS2U_Reply(client, "启动：cs2u_launch.exe --game \"<…>\\left4dead2.exe\" -- <你平时的启动参数>；卸载：关掉游戏即可，它不往游戏目录写任何文件。");
        CS2U_Reply(client, "服务器侧检测：菜单「客户端 / Client」页的 act:client_patch（QueryClientConVar cs2u_client）；相机与弹道本身仍只由服务器 cvar 决定。");
        return CS2U_ACT_DONE;
    }
    if (StrEqual(id, "facts"))
    {
        CS2U_Reply(client, "CS2 本机实测（docs\\82，1.42.0.1）：AK-47 30 发 aim 峰值 5.529408°，CsViewPunchAngle 峰值 2.106816°，弹道/相机 = 2.624533（旧 1.23 作废）。");
        CS2U_Reply(client, "CS2 档 = 相机 1.60 / 弹道 4.1993（比值 2.624533，ratio +1.6246）；多人档 = 1.60 / 1.60（压枪量=相机量，ratio 0）。");
        CS2U_Reply(client, "角度全由服务器 cvar 决定；客户端只在 ratio≠0 时把预测开火乘 (1+ratio)，自己不产生任何后坐。现场微调：sm_cs2u_split <相机> [图案]。");
        return CS2U_ACT_DONE;
    }
    return CS2U_ACT_NONE;
}

/* ---- shared select dispatcher -------------------------------------------- */

int CS2U_HandleSelect(Menu menu, MenuAction action, int client, int item, int ctx)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    if (action != MenuAction_Select)
        return 0;

    if (!CS2U_MenuEnabled(client))
        return 0;

    if (!CS2U_AuthCheck(client, "select"))
        return 0;

    char info[CS2U_MENU_INFO_LEN];
    menu.GetItem(item, info, sizeof(info));

    char ctxName[16];
    CS2U_CtxName(ctx, ctxName, sizeof(ctxName));
    CS2U_MenuSelectLog(client, ctxName, info);

    if (CS2U_MenuPager(client, info))
        return 0;

    if (StrEqual(info, "back"))
    {
        CS2U_MenuRoot(client, 0);
        return 0;
    }

    char parts[3][CS2U_MENU_INFO_LEN];
    int n = ExplodeString(info, ":", parts, 3, sizeof(parts[]));
    int page = (n >= 3) ? StringToInt(parts[2]) : 0;

    char id[32];
    if (n >= 2)
        strcopy(id, sizeof(id), parts[1]);

    if (StrContains(info, "cyc:", false) == 0 && n >= 2)
        CS2U_ApplyParamCycle(client, StringToInt(parts[1]));
    else if (StrContains(info, "act:", false) == 0 && n >= 2)
    {
        int acted = CS2U_DispatchAct(client, id);
        if (acted == CS2U_ACT_NONE)
            CS2U_NoteUnhandled(client, ctxName, info);   /* a row with no branch */
        else if (acted == CS2U_ACT_SWITCHED)
            return 0;                                    /* it already opened another page */
    }
    else
    {
        /* Anything that reaches here was routed to nothing. Saying so in the log is the
         * only way to find the next "I clicked it and nothing happened" without another
         * round of screenshots (docs\64 §5).  NOTE: an "act:" that matched no branch is
         * logged above; the prefix alone no longer counts as handled. */
        CS2U_NoteUnhandled(client, ctxName, info);
    }

    /* A reload (act:reload / menu_reset) clears the cached auth tier; re-resolve
     * once before rebuilding, otherwise the reopened page hides ROOT rows and
     * looks like the admin lost access for one click. */
    if (g_iClientTier[client] == CS2U_TIER_NONE)
        CS2U_AuthCheck(client, ctxName);

    CS2U_MenuByCtx(client, ctxName, page);
    return 0;
}

/* ---- handlers ------------------------------------------------------------ */

public int MenuHandler_Root(Menu menu, MenuAction action, int param1, int param2)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    if (action != MenuAction_Select)
        return 0;

    int client = param1;
    if (!CS2U_MenuEnabled(client))
        return 0;
    if (!CS2U_AuthCheck(client, "root"))
        return 0;

    char info[CS2U_MENU_INFO_LEN];
    menu.GetItem(param2, info, sizeof(info));
    CS2U_MenuSelectLog(client, "root", info);

    if (CS2U_MenuPager(client, info))
        return 0;

    if (StrEqual(info, "back"))
        return 0;   /* root is the top: close the menu */

    if (StrEqual(info, "adv.on"))
    {
        if (g_iClientTier[client] >= CS2U_TIER_ROOT)
        {
            g_bClientAdv[client] = true;
            CS2U_MenuRoot(client, 0);
        }
        return 0;
    }
    if (StrEqual(info, "adv.off"))
    {
        g_bClientAdv[client] = false;
        CS2U_MenuRoot(client, 0);
        return 0;
    }
    if (StrContains(info, "nav:", false) == 0)
    {
        char navCtx[16];
        strcopy(navCtx, sizeof(navCtx), info[4]);
        CS2U_MenuByCtx(client, navCtx, 0);
        return 0;
    }

    /* The root page carries one PARAMETER row too ("移动源 / Movement source
     * (点此切换)" = act:movementsource), and this handler used to fall straight
     * through to `return 0`: the menu closed and nothing happened. Route the same
     * ids the other pages use, then reopen the root so the row's value is fresh. */
    char parts[3][CS2U_MENU_INFO_LEN];
    int n = ExplodeString(info, ":", parts, 3, sizeof(parts[]));
    if (n >= 2 && StrEqual(parts[0], "act"))
    {
        if (StrEqual(parts[1], "movementsource"))
            CS2U_ActionMovementSource(client);
        else
            CS2U_NoteUnhandled(client, "root", info);
        CS2U_MenuRoot(client, 0);
        return 0;
    }

    CS2U_NoteUnhandled(client, "root", info);
    return 0;
}

/* 1.0.47 (docs\65): renamed from MenuHandler_Vanilla.  The page it serves replaced
 * its rows wholesale, so the handler does too -- including the two act rows it used
 * to match by hand, which is exactly the ":<page>" suffix trap docs\64 §5 pinned
 * (whole-string StrEqual on an item the emitter has already suffixed).  It is now
 * the shared dispatcher like every other context page, which strips the suffix once
 * and routes cyc:/act: the same way. */
public int MenuHandler_Local(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_LOCAL);
}

public int MenuHandler_Feel(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_FEEL);
}

public int MenuHandler_Move(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_MOVE);
}

public int MenuHandler_Cs16(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_CS16);
}

public int MenuHandler_Weapon(Menu menu, MenuAction action, int client, int item)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    if (action != MenuAction_Select)
        return 0;

    if (!CS2U_MenuEnabled(client))
        return 0;
    if (!CS2U_AuthCheck(client, "select"))
        return 0;

    char info[CS2U_MENU_INFO_LEN];
    menu.GetItem(item, info, sizeof(info));
    CS2U_MenuSelectLog(client, "weapons", info);

    if (CS2U_MenuPager(client, info))
        return 0;

    if (StrEqual(info, "back"))
    {
        CS2U_MenuMove(client, 0);
        return 0;
    }

    char parts[3][CS2U_MENU_INFO_LEN];
    int n = ExplodeString(info, ":", parts, 3, sizeof(parts[]));
    int page = (n >= 3) ? StringToInt(parts[2]) : 0;

    if (n >= 2 && StrEqual(parts[0], "wpn"))
    {
        if (StrEqual(parts[1], "reset"))
        {
            char msg[192];
            CS2U_WeaponResetAll(msg, sizeof(msg), CS2U_WPN_TBL_CS2);
            CS2U_Reply(client, "%s", msg);
            CS2U_ActionLog("weapon-speed reset table=cs2 by=%d", client);
            CS2U_MenuWeapon(client, page);
        }
        else
        {
            /* The value arrives on the next chat line; the page is reopened by
             * CS2U_WeaponHandleInput once it is applied. */
            CS2U_WeaponBeginInput(client, StringToInt(parts[1]), CS2U_WPN_TBL_CS2);
        }
    }
    return 0;
}

public int MenuHandler_Visual(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_VISUAL);
}

/* Environment page (1.0.12).  Four actions, no value cycling: the page is a
 * read-then-confirm flow, and apply itself refuses unless this client previewed
 * first (CS2U_EnvApply owns that gate, not the handler). */
public int MenuHandler_Env(Menu menu, MenuAction action, int client, int item)
{
    if (action == MenuAction_End)
    {
        delete menu;
        return 0;
    }
    if (action != MenuAction_Select)
        return 0;

    if (!CS2U_MenuEnabled(client))
        return 0;
    if (!CS2U_AuthCheck(client, "select"))
        return 0;

    char info[CS2U_MENU_INFO_LEN];
    menu.GetItem(item, info, sizeof(info));
    CS2U_MenuSelectLog(client, "env", info);

    if (CS2U_MenuPager(client, info))
        return 0;

    if (StrEqual(info, "back"))
    {
        CS2U_MenuMove(client, 0);
        return 0;
    }

    CS2U_EnvAction(client, info, true);
    return 0;
}

/**
 * One env row was chosen: "env.<action>" with MenuEmit's ":<page>" suffix.
 *
 * 1.0.13 split this by ':' only and read parts[1] -- but the row ids use a DOT
 * between "env" and the action, so "env.preview:0" exploded into
 * ["env.preview", "0"] and parts[1] was "0".  Every action row (detail /
 * preview / apply / undo) silently did nothing; only "back" worked, because its
 * id has no suffix.  Found by the owner clicking them on a listen server
 * (MENU-SELECT in the log proved the click arrived).  Strip the page by the
 * colon, compare the key whole -- and `sm_cs2u_menusel` feeds this same function
 * from RCON so the regression can be tested without a client.
 */
bool CS2U_EnvAction(int client, const char[] info, bool reRender)
{
    if (StrContains(info, "env.", false) != 0)
        return false;

    char key[CS2U_MENU_INFO_LEN];
    strcopy(key, sizeof(key), info);

    int page = 0;
    int colon = StrContains(key, ":");
    if (colon >= 0)
    {
        page = StringToInt(info[colon + 1]);
        key[colon] = '\0';
    }

    char msg[256];
    if (StrEqual(key, "env.detail"))
    {
        CS2U_EnvPrintDetail(client);
        CS2U_EnvNote(client, "探测已输出到聊天");
    }
    else if (StrEqual(key, "env.preview"))
    {
        CS2U_EnvPreview(client);
        int total = CS2U_EnvPlanTotal();
        if (total == 0)
            CS2U_EnvNote(client, "预览：无需改动");
        else
            CS2U_EnvNote(client, "预览 %d 项，差异见聊天", total);
    }
    else if (StrEqual(key, "env.apply"))
    {
        if (CS2U_EnvApply(client, msg, sizeof(msg)))
        {
            CS2U_Reply(client, "%s", msg);
            CS2U_EnvNote(client, "%s", msg);
        }
        else
        {
            CS2U_Reply(client, "未应用：%s", msg);
            CS2U_EnvNote(client, "未应用：%s", msg);
        }
    }
    else if (StrEqual(key, "env.undo"))
    {
        if (CS2U_EnvUndo(client, msg, sizeof(msg)))
        {
            CS2U_Reply(client, "%s", msg);
            CS2U_EnvNote(client, "%s", msg);
        }
        else
        {
            CS2U_Reply(client, "未撤销：%s", msg);
            CS2U_EnvNote(client, "未撤销：%s", msg);
        }
    }
    else
    {
        return false;
    }

    if (reRender)
        CS2U_MenuEnv(client, page);
    return true;
}

public int MenuHandler_Status(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_STATUS);
}

public int MenuHandler_Config(Menu menu, MenuAction action, int param1, int param2)
{
    return CS2U_HandleSelect(menu, action, param1, param2, CS2U_CTX_CONFIG);
}

/* ---- simple (plain language) status -------------------------------------- */

void CS2U_PrintSimpleStatus(int client)
{
    bool feelOn = CS2U_CvBool("cs2feel_enable");
    bool moveOn = CS2U_CvBool("cs2movement_enable");
    bool tracer = CS2U_CvBool("cs2u_tracer_enable");
    bool ballistics = CS2U_CvInt("cs2feel_ballistics_mode") != 0;

    CS2U_Reply(client, "当前效果（白话）：");
    if (feelOn)
    {
        if (ballistics)
            CS2U_Reply(client, "- 枪械：CS2 双通道（压枪 + 弹道修正）");
        else
            CS2U_Reply(client, "- 枪械：CS2 后坐力（压枪量 %.2f 倍）",
                       CS2U_CvFloat("cs2feel_recoil_scale"));
    }
    else
    {
        CS2U_Reply(client, "- 枪械：原生（CS2 手感关闭）");
    }
    CS2U_Reply(client, "- 移动：%s", moveOn ? "CS2 移动已开启" : "原生/关闭");
    CS2U_Reply(client, "- 弹道曳光：%s", tracer ? "开（服务器画子弹轨迹）" : "关");
    /* 1.0.45: this line used to name the active preset.  What a reader actually
     * needs from a one-line summary is which movement module is running -- the
     * same three-state the root title leads with. */
    int src = (g_cvUMovementSource != null) ? GetConVarInt(g_cvUMovementSource) : 1;
    CS2U_Reply(client, "- 移动源 / source：%s",
               src == 2 ? "cs1.6" : (src == 0 ? "原版 vanilla" : "cs2"));
    CS2U_Reply(client, "要逐项微调，请点“手感 / 移动与受伤”。");
}

/* ---- recoil structure ---------------------------------------------------- */

bool CS2U_RecoilIsSplit()
{
    return CS2U_RecoilIsOn()
        && CS2U_CvInt("cs2feel_ballistics_mode") != 0
        && CS2U_CvFloat("cs2feel_ballistics_scale") < -0.000001;
}

/* Climb is NOT split: ballistics_mode 1 with a POSITIVE scale means the bullet
 * eats more punch than the camera.  Treating it as split made the structure row
 * print the wrong label and, worse, clicking it silently overwrote the climb
 * structure while cs2u_bmode stayed 3. */
bool CS2U_RecoilIsClimb()
{
    return CS2U_RecoilIsOn()
        && CS2U_CvInt("cs2feel_ballistics_mode") != 0
        && CS2U_CvFloat("cs2feel_ballistics_scale") > 0.000001;
}

bool CS2U_RecoilIsOn()
{
    return CS2U_CvBool("cs2feel_enable") && (CS2U_CvInt("cs2feel_recoil_mode") != 0);
}

void CS2U_RecoilLabel(char[] out, int maxlen)
{
    char scales[32];
    CS2U_BmodeScalesShort(scales, sizeof(scales));
    if (!CS2U_RecoilIsOn())
        strcopy(out, maxlen, "关闭 / off（cs2feel 未启用）");
    else if (CS2U_RecoilIsClimb())
        Format(out, maxlen, "爬升 / climb %s", scales);
    else if (CS2U_RecoilIsSplit())
        Format(out, maxlen, "分离 / split %s", scales);
    else
        Format(out, maxlen, "匹配 / matched %s", scales);
}

void CS2U_RecoilRatio(char[] out, int maxlen)
{
    float cam = CS2U_CvFloat("cs2feel_recoil_scale");
    float off = CS2U_CvFloat("cs2feel_ballistics_scale");
    if (!CS2U_RecoilIsSplit() || FloatAbs(cam) < 0.000001)
        strcopy(out, maxlen, "0.0");
    else
        Format(out, maxlen, "%.6f", off / cam);
}

bool CS2U_ParamSetValue(const char[] cvar, const char[] value, char[] err, int errLen)
{
    int idx = CS2U_ParamFind(cvar);
    if (idx < 0)
    {
        Format(err, errLen, "%s is not a managed parameter", cvar);
        return false;
    }
    /* The undo point is taken inside CS2U_ParamSet (see CS2U_MaybeSnapshot in
     * cs2u_params.sp): one write path, one rule.  This wrapper stays a name
     * resolver. */
    return CS2U_ParamSet(idx, value, err, errLen);
}

bool CS2U_ApplyRecoil(bool split, char[] msg, int maxlen)
{
    char err[128], persistMsg[128];
    err[0] = '\0';

    if (!CS2U_ParamSetValue("cs2feel_enable", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_mode", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_view_scale", "1.0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_scale", split ? "1.10" : "1.0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_mode", split ? "1" : "0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_scale", split ? "-0.10" : "0.0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_yaw", split ? "1" : "0", err, sizeof(err)))
    {
        Format(msg, maxlen, "rejected: %s", err);
        return false;
    }

    if (!CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
    {
        Format(msg, maxlen, "applied, but writing the config failed: %s", persistMsg);
        return false;
    }

    CS2U_PublishAimRatio();
    if (split)
        strcopy(msg, maxlen, "已切到 CS2 原生：相机 1.10 / 弹道 1.00 倍表值");
    else
        strcopy(msg, maxlen, "已切到匹配：相机与弹道同一个场（所见即所中）");
    return true;
}

/* ---- trajectory mode ----------------------------------------------------- */

int CS2U_BmodeBase()
{
    int m = (g_cvUBmode != null) ? GetConVarInt(g_cvUBmode) : CS2U_CvInt("cs2u_bmode");
    if (m == CS2U_BMODE_LEGACY_CLIMB)
        m = CS2U_BMODE_TR40;                 /* old weak climb -> the measured one */
    if (m < CS2U_BMODE_AUTO || m > CS2U_BMODE_MULTI)
        m = CS2U_BMODE_AUTO;
    return m;
}

/* How much of the lobby would still be shown wall holes that contradict the
 * hits; -1.0 = nobody to ask.  "on" is any non-zero decal pool.
 *
 * 1.0.51 (docs\69): the probe used to be the Left4Neko aim-sync module.  It is
 * now the STOCK engine cvar r_decals, so the answer does not depend on anyone
 * installing a client plugin -- and an unanswered client counts as ON, i.e. the
 * policy assumes lying decals until the client proves otherwise. */
float CS2U_BmodeDecalsOn(int &total, int &on)
{
    total = 0;
    on = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || IsFakeClient(i))
            continue;
        total++;
        if (!g_bDecalAnswered[i] || g_bDecalsOn[i])
            on++;
    }
    if (total == 0)
        return -1.0;
    return float(on) / float(total);
}

int CS2U_BmodeEffective(int &uPercent)
{
    int base = CS2U_BmodeBase();
    int total = 0, on = 0;
    float u = CS2U_BmodeDecalsOn(total, on);
    uPercent = (u < 0.0) ? 100 : RoundToNearest(u * 100.0);

    if (base == CS2U_BMODE_TR40 || base == CS2U_BMODE_MULTI)
        return base;
    /* AUTO: a climb structure is safe-ish only where the wall cannot contradict
     * it.  More than half the lobby still drawing decals -> take the matched
     * structure.  Same three states and thresholds as 1.0.50; only the source
     * of the fraction changed. */
    if (u < 0.0 || u > 0.50)
        return CS2U_BMODE_MULTI;
    return CS2U_BMODE_TR40;
}

void CS2U_BmodeRequirements(int mode, char[] out, int maxlen)
{
    if (mode == CS2U_BMODE_TR40)
        Format(out, maxlen, "客户端：r_decals 0 才看不到那排错孔（client\\cs2u_client.cfg → cs2u_client_on，改完重进地图）；留着也照常能打");
    else
        Format(out, maxlen, "客户端：什么都不用装（服务器 matched，相机 = 弹道，所见即所中）；r_decals 保持默认 2048");
}

bool CS2U_BmodeApply(int mode, char[] msg, int maxlen)
{
    char err[128], persistMsg[128];
    err[0] = '\0';
    bool climb = (mode == CS2U_BMODE_TR40);

    if (climb)
    {
        if (!CS2U_ParamSetValue("cs2feel_enable", "1", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_recoil_mode", "1", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_recoil_view_scale", "1.0", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_recoil_scale", "1.0", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_ballistics_mode", "1", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_ballistics_scale", "1.20", err, sizeof(err))
         || !CS2U_ParamSetValue("cs2feel_ballistics_yaw", "1", err, sizeof(err)))
        {
            Format(msg, maxlen, "rejected: %s", err);
            return false;
        }
        if (!CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
        {
            Format(msg, maxlen, "applied, but writing the config failed: %s", persistMsg);
            return false;
        }
        CS2U_PublishAimRatio();
        strcopy(msg, maxlen, "已切到单人·TR-40：相机 1.00 / 弹道 2.20（实测弹孔比准星高约 5°；想看不到它：r_decals 0）");
        return true;
    }

    if (!CS2U_ParamSetValue("cs2feel_enable", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_mode", "1", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_view_scale", "1.0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_recoil_scale", "1.21", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_mode", "0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_scale", "0.0", err, sizeof(err))
     || !CS2U_ParamSetValue("cs2feel_ballistics_yaw", "0", err, sizeof(err)))
    {
        Format(msg, maxlen, "rejected: %s", err);
        return false;
    }
    if (!CS2U_PersistLive(persistMsg, sizeof(persistMsg)))
    {
        Format(msg, maxlen, "applied, but writing the config failed: %s", persistMsg);
        return false;
    }
    CS2U_PublishAimRatio();
    strcopy(msg, maxlen, "已切到多人模式：服务器 matched（相机 = 弹道）");
    return true;
}

/* Async answer for QueryClientConVar on the stock decal cvar.
 *
 *   data == 0  timer-driven sample (join / map start) -> feeds the AUTO policy
 *   data == 1  "detect my client" on the visual page and the status page
 *   data == 2  the "you just moved the seven cvars into split" note
 *   data == 3  the trajectory-mode row readout
 *
 * 1.0.51 (docs\69) replaced the Left4Neko aim-sync probe with this one.  The
 * old callback had to say "module not installed, decals will not follow"; the
 * new one can say what the player actually has, because r_decals is a stock
 * engine cvar every client answers (flags 0 -- see CS2U_CLIENT_DECAL_CVAR). */
public void OnClientDecalQuery(QueryCookie cookie, int client, ConVarQueryResult result,
                               const char[] cvarName, const char[] cvarValue, any data)
{
    if (client <= 0 || client > MaxClients)
        return;

    bool answered = (result == ConVarQuery_Okay);
    int  pool     = answered ? StringToInt(cvarValue) : -1;

    /* A failed query stays UNANSWERED, which the policy counts as "decals on":
     * one query is cheap, but re-asking on every join is not, so the pessimistic
     * default is what the lobby gets until the client answers. */
    g_bDecalAnswered[client] = answered;
    g_bDecalsOn[client]      = answered && (pool > 0);
    CS2U_Log("[client] client=%d answered=%d r_decals=%s decals_on=%d",
             client, answered ? 1 : 0, cvarValue, g_bDecalsOn[client] ? 1 : 0);

    if (data == 2)
    {
        if (!answered)
            CS2U_Reply(client, "[cs2_split] 无法确认客户端贴花（查询失败 %d）。控制台自查：r_decals", view_as<int>(result));
        else if (pool > 0)
            CS2U_Reply(client, "[cs2_split] 你的 r_decals = %s：墙上的孔画在相机方向，比命中低。要关掉：r_decals 0，然后重进地图。", cvarValue);
        else
            CS2U_Reply(client, "[cs2_split] 你的 r_decals = 0：那排错孔已经看不到。子弹/命中不受影响。");
        return;
    }

    if (data == 1 || data == 3)
    {
        if (!answered)
            CS2U_Reply(client, "客户端呈现：查询失败（%d）。没有插件也能改：r_decals（见 !cs2u → 视觉与准星）。", view_as<int>(result));
        else if (pool > 0)
            CS2U_Reply(client, "客户端呈现：r_decals = %s（贴花开着%s）", cvarValue,
                       data == 3 ? "；此结构下弹孔与命中不一致" : "");
        else
            CS2U_Reply(client, "客户端呈现：r_decals = 0（贴花池空：没有会说谎的弹孔）");
        if (data == 1)
            return;
    }

    if (g_bBmodePrompted || CS2U_BmodeBase() == CS2U_BMODE_MULTI)
        return;
    int total = 0, on = 0;
    float u = CS2U_BmodeDecalsOn(total, on);
    if (u >= 0.20 && u <= 0.50 && on > 0)
    {
        g_bBmodePrompted = true;
        PrintToChatAll("[CS2Unified] 弹道模式 auto：%d/%d 位玩家的客户端还开着贴花（r_decals），分离时那些孔不跟随命中。", on, total);
    }
}

/* 1.0.52 (docs\70): is the getter-only client module loaded?  The module
 * registers its own cvar (value = version), so this is a plain read, not a
 * guess.  Nothing here can turn the module on: the server never writes client
 * state, it only publishes cs2u_aim_ratio for whoever has it. */
public void OnClientPatchQuery(QueryCookie cookie, int client, ConVarQueryResult result,
                               const char[] cvarName, const char[] cvarValue, any data)
{
    if (client <= 0 || client > MaxClients)
        return;
    if (result == ConVarQuery_Okay)
        CS2U_Reply(client, "客户端模块：已装 cs2u_client = %s（开着就是 getter 补丁已生效，弹孔跟弹道）", cvarValue);
    else if (result == ConVarQuery_NotFound)
        CS2U_Reply(client, "客户端模块：未装（弹孔仍画在相机方向；想看不到那排错孔就 r_decals 0）");
    else
        CS2U_Reply(client, "客户端模块：查询失败（%d）", view_as<int>(result));
}

public Action Timer_BmodeQueryOne(Handle timer, any client)
{
    if (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client))
        QueryClientConVar(client, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 0);
    return Plugin_Stop;
}

public Action Timer_BmodeQueryAll(Handle timer, any data)
{
    for (int i = 1; i <= MaxClients; i++)
    {
        if (!IsClientInGame(i) || IsFakeClient(i))
            continue;
        QueryClientConVar(i, CS2U_CLIENT_DECAL_CVAR, OnClientDecalQuery, 0);
    }
    return Plugin_Stop;
}

void CS2U_BmodeQuerySoon(int client)
{
    CreateTimer(5.0, Timer_BmodeQueryOne, client, TIMER_FLAG_NO_MAPCHANGE);
}

void CS2U_BmodeQueryAllSoon()
{
    CreateTimer(12.0, Timer_BmodeQueryAll, 0, TIMER_FLAG_NO_MAPCHANGE);
}
