/**
 * cs2u_weapon.sp -- the per-weapon ground speed table, editable from the menu.
 *
 * Why a separate module and not 18 managed parameters
 *   CS2U_MAX_PARAMS is 40 and the unified layer is already at 39 (water was the
 *   last slot).  The weapon table is also a different kind of value: it is a
 *   *file-backed map* owned by cs2movement (configs/cs2movement_weapons.cfg,
 *   loaded by CS2M_MoveLoadWeaponTable into g_mWeaponSpeeds), not a ConVar.
 *   Forcing 18 entries into the parameter table would need a capacity bump in
 *   three places plus a new preset column, for values nobody switches per
 *   preset.  So this module keeps its own ordered table and writes the same
 *   file cs2movement reads.
 *
 * Why an ordered table in code
 *   g_mWeaponSpeeds is a StringMap: no order, no labels.  The menu needs a
 *   stable list, so the class order and the Chinese labels live here, and
 *   g_fWpnDefault carries the shipped CS2 reference value for
 *   "restore defaults".  The file stays the source of truth at boot; this table
 *   is the fallback for a missing entry and the definition of "default".
 *
 * Persistence
 *   Every edit rewrites configs/cs2movement_weapons.cfg immediately (tmp file ->
 *   .bak -> rename), because a map change or `sm_cs2movement_reload` re-reads
 *   that file and would otherwise silently revert the value.  The in-memory
 *   StringMap is updated first, so the change is already live for the next tick
 *   even if the write fails -- in that case the caller reports the write error
 *   instead of pretending it persisted.
 */

#if defined _cs2u_weapon_included
 #endinput
#endif
#define _cs2u_weapon_included

#define CS2U_WEAPON_COUNT        18
#define CS2U_WEAPON_CLASS_LEN    64
#define CS2U_WEAPON_LABEL_LEN    48
#define CS2U_WEAPON_MIN_SPEED    50.0
#define CS2U_WEAPON_MAX_SPEED    1000.0
#define CS2U_WEAPON_INPUT_TIMEOUT 60.0

/* Order matters: it is the menu order and the order written back to the file.
 * Grouped by weapon family so the page reads like the game's loadout. */
char g_sWpnClass[CS2U_WEAPON_COUNT][CS2U_WEAPON_CLASS_LEN] = {
    "weapon_rifle",            /* M16 */
    "weapon_rifle_ak47",
    "weapon_rifle_desert",     /* SCAR */
    "weapon_rifle_sg552",
    "weapon_smg",
    "weapon_smg_silenced",
    "weapon_smg_mp5",
    "weapon_pistol",
    "weapon_pistol_magnum",
    "weapon_hunting_rifle",
    "weapon_sniper_scout",
    "weapon_sniper_military",
    "weapon_sniper_awp",
    "weapon_shotgun_chrome",
    "weapon_shotgun_spas",
    "weapon_pumpshotgun",
    "weapon_melee",
    "weapon_chainsaw"
};

char g_sWpnLabel[CS2U_WEAPON_COUNT][CS2U_WEAPON_LABEL_LEN] = {
    "M16 步枪",
    "AK-47",
    "沙漠步枪 SCAR",
    "SG552",
    "Uzi 冲锋枪",
    "消音冲锋枪",
    "MP5",
    "手枪",
    "马格南手枪",
    "猎枪（木狙）",
    "Scout 轻狙",
    "军用狙击",
    "AWP",
    "铬合金霰弹",
    "SPAS 霰弹",
    "泵动霰弹",
    "近战武器",
    "电锯"
};

/* docs\56 phase 4c: the English half of every weapon row, index-aligned with
 * g_sWpnLabel above (same 18 classes, same order -- CS2U_WeaponRefresh walks both).
 * The Chinese half is the operator's name; this is what the row shows after the
 * slash. Kept to one or two words on purpose: a row now carries two labels, and the
 * engine clips an over-long item mid-word (docs\57 section 4 item 5), so the density
 * is the same one the 53 parameter rows use. */
char g_sWpnLabelEn[CS2U_WEAPON_COUNT][CS2U_WEAPON_LABEL_LEN] = {
    "M16 rifle",
    "AK-47",
    "SCAR",
    "SG552",
    "Uzi SMG",
    "silenced SMG",
    "MP5",
    "pistol",
    "Magnum",
    "hunting rifle",
    "Scout",
    "military sniper",
    "AWP",
    "chrome shotgun",
    "SPAS",
    "pump shotgun",
    "melee",
    "chainsaw"
};

/* Shipped CS2 reference values -- identical to configs/cs2movement_weapons.cfg
 * and to the inline fallbacks in CS2M_MoveWeaponSpeed().  "Restore defaults"
 * writes these back. */
float g_fWpnDefault[CS2U_WEAPON_COUNT] = {
    215.0, 215.0, 225.0, 225.0,
    240.0, 240.0, 240.0,
    240.0, 230.0,
    230.0, 230.0, 230.0, 200.0,
    230.0, 230.0, 230.0,
    250.0, 250.0
};

float g_fWpnCurrent[CS2U_WEAPON_COUNT];

/* docs\56 phase 3b-2a: the cs1.6 table's values for the SAME 18 managed classes,
 * in the same order. Aligned by machine on 2026-12-11 -- every managed class exists
 * in configs/cs16movement_weapons.cfg, and that file carries TWO EXTRA keys
 * (weapon_autoshotgun, weapon_grenade_launcher) that this menu does NOT manage and
 * must never delete. That is why the cs1.6 write path (3b-2b) has to edit the file
 * in place instead of rewriting it from this table: a rewrite would drop them and
 * silently send those two guns back to the engine cap. */
float g_fCs16WpnDefault[CS2U_WEAPON_COUNT] = {
    230.0, 221.0, 230.0, 240.0,
    250.0, 250.0, 250.0,
    250.0, 250.0,
    260.0, 260.0, 230.0, 210.0,
    230.0, 230.0, 230.0,
    250.0, 250.0
};

float g_fCs16WpnCurrent[CS2U_WEAPON_COUNT];

/* 1.0.50 (docs\65 §十): the two tables are now INDEPENDENT and each page is bound to
 * exactly one of them.  Before this the same page followed the movement source
 * (source==2 -> cs1.6 table), which meant: with cs1.6 selected you could not see or
 * edit the cs2 table at all, and with cs2 selected the cs16 page had no entry.  The
 * owner asked for both, side by side, with the source only deciding WHICH ONE RUNS.
 *
 *   CS2U_WPN_TBL_CS2   configs\cs2movement_weapons.cfg   (nested blocks, read by CS2M_MoveLoadWeaponTable)
 *   CS2U_WPN_TBL_CS16  configs\cs16movement_weapons.cfg  (flat "class" "speed", read by the cs16 package)
 *
 * Both files stay on disk and both keep their values; switching the movement source
 * switches which table the model consumes, and nothing is copied or cleared. */
#define CS2U_WPN_TBL_CS2   0
#define CS2U_WPN_TBL_CS16  1
#define CS2U_WPN_TBL_BOTH -1

/* Chat input state: the menu row only says "which weapon"; the value arrives on
 * the next `say`.  0 = no pending edit for that slot.  The TABLE has to be part of
 * the pending state: two pages can both be waiting on the same client, and the line
 * that arrives must land in the table whose page said "type a number". */
bool  g_bWpnInput[MAXPLAYERS + 1];
int   g_iWpnInput[MAXPLAYERS + 1];
int   g_iWpnInputTable[MAXPLAYERS + 1];
float g_fWpnInputAt[MAXPLAYERS + 1];

int   g_iWpnEdits = 0;   /* telemetry: edits written this session */

void CS2U_WeaponInit()
{
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        g_fWpnCurrent[i] = g_fWpnDefault[i];
        g_fCs16WpnCurrent[i] = g_fCs16WpnDefault[i];
    }
    CS2U_WeaponRefresh(CS2U_WPN_TBL_BOTH);

    /* Console surface for the same table: an admin on RCON cannot click a menu,
     * and the runtime tests need a scriptable entry point. */
    RegAdminCmd("sm_cs2u_weapons", Cmd_Weapons, ADMFLAG_ROOT,
                "List / set a per-weapon ground speed table (sm_cs2u_weapons [cs16] [<class|index>] [<speed>] | reset); cs16 picks the cs1.6 file.");
}

/* Pull the live values out of the movement StringMap.  Called on init and
 * after every write/reload, so the page never shows a stale number. */
void CS2U_WeaponRefresh(int table = CS2U_WPN_TBL_BOTH)
{
    if (table == CS2U_WPN_TBL_CS16 || table == CS2U_WPN_TBL_BOTH)
    {
        /* The cs1.6 package reads that file ONCE at boot, so re-reading it here -- the
         * entry point the edit path calls after every write -- is what makes an edit
         * take effect without a map change or a plugin reload.  Only asked for when the
         * cs16 table is the one being shown or written. */
        CS2UE_ReloadCs16Weapons();
        CS2U_WeaponReadCs16();
    }
    if (table == CS2U_WPN_TBL_CS16)
        return;

    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        float speed = 0.0;
        if (CS2UE_WeaponSpeedLookup(g_sWpnClass[i], speed))
            g_fWpnCurrent[i] = speed;
        else
            g_fWpnCurrent[i] = g_fWpnDefault[i];
    }
}

float CS2U_WeaponSpeed(int idx, int table = CS2U_WPN_TBL_CS2)
{
    if (idx < 0 || idx >= CS2U_WEAPON_COUNT)
        return 0.0;
    return (table == CS2U_WPN_TBL_CS16) ? g_fCs16WpnCurrent[idx] : g_fWpnCurrent[idx];
}

/* Shipped default for the table being shown, so "* 已改" is measured against the
 * right reference. */
float CS2U_WeaponDefault(int idx, int table = CS2U_WPN_TBL_CS2)
{
    if (idx < 0 || idx >= CS2U_WEAPON_COUNT)
        return 0.0;
    return (table == CS2U_WPN_TBL_CS16) ? g_fCs16WpnDefault[idx] : g_fWpnDefault[idx];
}

int CS2U_WeaponFind(const char[] token)
{
    if (token[0] == '\0')
        return -1;
    /* Accept the list index as well as the class name: typing
     * `sm_cs2u_weapons 3 220` is shorter than the full class. */
    if (CS2U_IsNumericString(token))
    {
        int idx = StringToInt(token);
        return (idx >= 0 && idx < CS2U_WEAPON_COUNT) ? idx : -1;
    }
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
        if (StrEqual(g_sWpnClass[i], token, false))
            return i;
    return -1;
}

/**
 * Set one weapon speed: memory first (takes effect on the next tick), then the
 * file (survives map changes and reloads).  Returns false only for a bad range
 * or a failed write; the message says which.
 */
bool CS2U_WeaponSet(int idx, float speed, char[] msg, int msgLen, int table = CS2U_WPN_TBL_CS2)
{
    if (idx < 0 || idx >= CS2U_WEAPON_COUNT)
    {
        Format(msg, msgLen, "weapon index %d out of range", idx);
        return false;
    }
    /* docs\56 phase 3b-2a: read-only under cs1.6 until 3b-2b lands the in-place
     * writer. The page already DISPLAYS the cs1.6 numbers (that is honest), so
     * letting a write through here would send the value to the cs2 table while the
     * operator is looking at the cs1.6 one -- the worst possible mix-up. Refusing is
     * the only state that cannot mislead. */
    if (speed < CS2U_WEAPON_MIN_SPEED || speed > CS2U_WEAPON_MAX_SPEED)
    {
        Format(msg, msgLen, "%s 超出范围 %.0f–%.0f u/s",
               g_sWpnLabel[idx], CS2U_WEAPON_MIN_SPEED, CS2U_WEAPON_MAX_SPEED);
        return false;
    }

    /* 1.0.50: the table is the caller's choice, not the movement source's.  The cs16
     * page always writes the cs1.6 file (in place, keeping its two extra keys), the
     * cs2 page always writes the cs2 file -- so an edit can never land in the table the
     * operator is looking at. */
    if (table == CS2U_WPN_TBL_CS16)
    {
        g_fCs16WpnCurrent[idx] = speed;
        char err[128];
        if (!CS2U_WeaponWriteCs16File(err, sizeof(err)))
        {
            Format(msg, msgLen, "写 cs1.6 表失败：%s", err);
            return false;
        }
        CS2UE_ReloadCs16Weapons();
        Format(msg, msgLen, "%s → %.0f u/s（cs1.6 表已写盘并重载）",
               g_sWpnLabel[idx], speed);
        return true;
    }

    CS2UE_SetWeaponSpeed(g_sWpnClass[idx], speed);
    g_fWpnCurrent[idx] = speed;
    g_iWpnEdits++;

    char err[192];
    if (!CS2U_WeaponWriteFile(err, sizeof(err)))
    {
        Format(msg, msgLen, "%s = %.0f（内存已生效，但写盘失败：%s）",
               g_sWpnLabel[idx], speed, err);
        return false;
    }

    Format(msg, msgLen, "%s（%s）= %.0f u/s，已写盘",
           g_sWpnLabel[idx], g_sWpnClass[idx], speed);
    return true;
}

/* Put every entry back to the shipped CS2 value and write once. */
bool CS2U_WeaponResetAll(char[] msg, int msgLen, int table = CS2U_WPN_TBL_CS2)
{
    /* Same split as CS2U_WeaponSet: reset the table the page is bound to. */
    if (table == CS2U_WPN_TBL_CS16)
    {
        for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
            g_fCs16WpnCurrent[i] = g_fCs16WpnDefault[i];
        char err[128];
        if (!CS2U_WeaponWriteCs16File(err, sizeof(err)))
        {
            Format(msg, msgLen, "恢复 cs1.6 默认值写盘失败：%s", err);
            return false;
        }
        CS2UE_ReloadCs16Weapons();
        Format(msg, msgLen, "已恢复 %d 件 cs1.6 武器默认速度并写盘", CS2U_WEAPON_COUNT);
        return true;
    }
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        CS2UE_SetWeaponSpeed(g_sWpnClass[i], g_fWpnDefault[i]);
        g_fWpnCurrent[i] = g_fWpnDefault[i];
    }
    g_iWpnEdits++;

    char err[192];
    if (!CS2U_WeaponWriteFile(err, sizeof(err)))
    {
        Format(msg, msgLen, "已恢复 %d 件武器的默认值（内存），但写盘失败：%s",
               CS2U_WEAPON_COUNT, err);
        return false;
    }

    Format(msg, msgLen, "已恢复 %d 件武器的默认速度并写盘", CS2U_WEAPON_COUNT);
    return true;
}

void CS2U_WeaponPath(char[] path, int maxlen)
{
    BuildPath(Path_SM, path, maxlen, "configs/cs2movement_weapons.cfg");
}

/* docs\56 phase 3b-2a: the cs1.6 table's own path. Same directory, different file,
 * and a DIFFERENT on-disk shape (single-line `"class" "speed"` pairs instead of the
 * cs2 nested blocks), which is why the reader below is separate rather than a
 * parameter on the cs2 one. */
void CS2U_WeaponPathCs16(char[] path, int maxlen)
{
    BuildPath(Path_SM, path, maxlen, "configs/cs16movement_weapons.cfg");
}

/* docs\56 phase 3b-2a: read the cs1.6 table into g_fCs16WpnCurrent so the menu shows
 * the numbers the package is actually using. A missing file or a missing key falls
 * back to the shipped default instead of zero -- a zero would render as "0 u/s" and
 * look like a real setting. */
void CS2U_WeaponReadCs16()
{
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
        g_fCs16WpnCurrent[i] = g_fCs16WpnDefault[i];

    char path[PLATFORM_MAX_PATH];
    CS2U_WeaponPathCs16(path, sizeof(path));
    if (!FileExists(path))
        return;

    KeyValues kv = new KeyValues("Weapons");
    if (!kv.ImportFromFile(path))
    {
        delete kv;
        return;
    }
    if (kv.GotoFirstSubKey(false))
    {
        do
        {
            char cls[CS2U_WEAPON_CLASS_LEN];
            kv.GetSectionName(cls, sizeof(cls));
            float v = kv.GetFloat(NULL_STRING, 0.0);
            if (v <= 0.0)
                continue;
            for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
            {
                if (StrEqual(cls, g_sWpnClass[i], false))
                {
                    g_fCs16WpnCurrent[i] = v;
                    break;
                }
            }
        } while (kv.GotoNextKey(false));
    }
    delete kv;
}

/* Format a speed the way a human writes it: 215, not 215.0000. */
void CS2U_WeaponFormatSpeed(float speed, char[] out, int maxlen)
{
    if (FloatAbs(speed - float(RoundToNearest(speed))) < 0.0005)
        Format(out, maxlen, "%.0f", speed);
    else
        Format(out, maxlen, "%.3f", speed);
}

/**
 * Rewrite configs/cs2movement_weapons.cfg in the exact nested shape
 * CS2M_MoveLoadWeaponTable() expects:
 *
 *     "CS2MovementWeapons"
 *     {
 *         "weapon_rifle"
 *         {
 *             "speed" "215"
 *         }
 *     }
 *
 * tmp -> (old -> .bak) -> rename: a crash mid-write leaves either the old file
 * or a complete new one, never a half table.  Comments are regenerated (the
 * KeyValues writer cannot preserve them).
 */
bool CS2U_WeaponWriteFile(char[] err, int errLen)
{
    char path[PLATFORM_MAX_PATH];
    CS2U_WeaponPath(path, sizeof(path));

    char tmp[PLATFORM_MAX_PATH];
    Format(tmp, sizeof(tmp), "%s.tmp", path);

    File f = OpenFile(tmp, "wt");
    if (f == null)
    {
        Format(err, errLen, "cannot open %s for writing", tmp);
        return false;
    }

    f.WriteLine("// ===========================================================================");
    f.WriteLine("// CS2Movement_L4D2 -- per-weapon ground speed table");
    f.WriteLine("// ---------------------------------------------------------------------------");
    f.WriteLine("// Written by CS2Unified (sm_cs2u_weapons / the in-game menu).  Edits made");
    f.WriteLine("// here by hand are read at map start, but the next edit from the menu");
    f.WriteLine("// rewrites the whole file.");
    f.WriteLine("//");
    f.WriteLine("// L4D2 weapon class -> CS2 ground speed (u/s).  Unknown classes fall back to");
    f.WriteLine("// cs2movement_base_speed.  ASCII only.");
    f.WriteLine("// ===========================================================================");
    f.WriteLine("");
    f.WriteLine("\"CS2MovementWeapons\"");
    f.WriteLine("{");

    char num[32];
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        CS2U_WeaponFormatSpeed(g_fWpnCurrent[i], num, sizeof(num));
        f.WriteLine("    \"%s\"", g_sWpnClass[i]);
        f.WriteLine("    {");
        f.WriteLine("        \"speed\" \"%s\"", num);
        f.WriteLine("    }");
        if (i != CS2U_WEAPON_COUNT - 1)
            f.WriteLine("");
    }

    f.WriteLine("}");
    f.Close();

    char bak[PLATFORM_MAX_PATH];
    Format(bak, sizeof(bak), "%s.bak", path);
    if (FileExists(bak))
        DeleteFile(bak);

    if (FileExists(path) && !RenameFile(bak, path))
    {
        DeleteFile(tmp);
        Format(err, errLen, "cannot move %s aside", path);
        return false;
    }

    if (!RenameFile(path, tmp))
    {
        /* Put the previous table back: a failed write must not lose the file. */
        if (FileExists(bak))
            RenameFile(path, bak);
        DeleteFile(tmp);
        Format(err, errLen, "cannot move %s into place", path);
        return false;
    }

    return true;
}

/* docs\56 phase 3b-2b: the cs1.6 file's entry shape is ONE line per weapon
 * (`"weapon_rifle" "230"`), unlike cs2's nested blocks. These three helpers work on
 * that shape and nothing else. */

/* Copy the first quoted token of a line. False when the line is not a single-line
 * key/value entry (comments, braces, the header prose). */
bool CS2U_WeaponLineClass(const char[] line, char[] cls, int maxlen)
{
    int n = strlen(line);
    int i = 0;
    while (i < n && (line[i] == ' ' || line[i] == '\t')) i++;
    if (i >= n || line[i] != '"')
        return false;
    i++;
    int start = i;
    while (i < n && line[i] != '"') i++;
    if (i >= n)
        return false;
    int len = i - start;
    if (len <= 0 || len >= maxlen)
        return false;
    for (int k = 0; k < len; k++)
        cls[k] = line[start + k];
    cls[len] = '\0';
    /* A key qualifies only when a quoted value follows on the SAME line. The nested
     * cs2 shape has the key alone on its line, so it would not be rewritten by this
     * path even if the files were swapped by mistake. */
    i++;
    while (i < n && (line[i] == ' ' || line[i] == '\t')) i++;
    return (i < n && line[i] == '"');
}

/* Managed index of a `"class" "value"` line, or -1. */
int CS2U_WeaponLineIndex(const char[] line)
{
    char cls[CS2U_WEAPON_CLASS_LEN];
    if (!CS2U_WeaponLineClass(line, cls, sizeof(cls)))
        return -1;
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        if (StrEqual(cls, g_sWpnClass[i], false))
            return i;
    }
    return -1;
}

/* Replace the quoted value while keeping the line's own leading whitespace and any
 * trailing text. Everything the file says about a weapon it does not manage is
 * untouched because it never reaches this function. */
void CS2U_WeaponReplaceLineValue(char[] line, int maxlen, float speed)
{
    int n = strlen(line);
    int i = 0;
    while (i < n && (line[i] == ' ' || line[i] == '\t')) i++;
    i++;                                        /* opening quote of the class */
    while (i < n && line[i] != '"') i++;
    i++;                                        /* closing quote */
    while (i < n && (line[i] == ' ' || line[i] == '\t')) i++;
    int q = i;                                  /* opening quote of the value */
    i++;
    while (i < n && line[i] != '"') i++;
    if (i >= n)
        return;

    char head[512], rest[64], num[32];
    for (int k = 0; k <= q; k++)
        head[k] = line[k];
    head[q + 1] = '\0';
    strcopy(rest, sizeof(rest), line[i + 1]);
    CS2U_WeaponFormatSpeed(speed, num, sizeof(num));
    Format(line, maxlen, "%s%s\"%s", head, num, rest);
}

/**
 * docs\56 phase 3b-2b: rewrite the cs1.6 table IN PLACE.
 *
 * It must NOT regenerate the file. configs/cs16movement_weapons.cfg carries
 *   - two keys this menu does not manage (weapon_autoshotgun, weapon_grenade_launcher),
 *   - a header saying which numbers are [table] vs [choice],
 *   - the CS 1.6 source values for the record.
 * A rewrite-from-table -- which is exactly what the cs2 path does -- would drop all
 * of that and silently send those two guns back to the engine cap.
 *
 * So: read line by line, replace the value on lines whose key is one of the 18 we
 * manage, copy everything else verbatim, tmp -> (old -> .bak) -> rename.
 */
bool CS2U_WeaponWriteCs16File(char[] err, int errLen)
{
    char path[PLATFORM_MAX_PATH];
    CS2U_WeaponPathCs16(path, sizeof(path));
    if (!FileExists(path))
    {
        Format(err, errLen, "缺少 %s（本插件不自建 cs1.6 表）", path);
        return false;
    }

    char tmp[PLATFORM_MAX_PATH];
    Format(tmp, sizeof(tmp), "%s.tmp", path);

    File fin = OpenFile(path, "r");
    if (fin == null)
    {
        Format(err, errLen, "cannot read %s", path);
        return false;
    }
    File fout = OpenFile(tmp, "wt");
    if (fout == null)
    {
        delete fin;
        Format(err, errLen, "cannot open %s for writing", tmp);
        return false;
    }

    char line[512];
    int replaced = 0;
    while (!fin.EndOfFile())
    {
        if (!fin.ReadLine(line, sizeof(line)))
            break;
        int idx = CS2U_WeaponLineIndex(line);
        if (idx >= 0)
        {
            CS2U_WeaponReplaceLineValue(line, sizeof(line), g_fCs16WpnCurrent[idx]);
            replaced++;
        }
        fout.WriteLine("%s", line);
    }
    delete fin;
    delete fout;

    if (replaced == 0)
    {
        /* Refusing beats writing a file that lost every key because the shape changed. */
        DeleteFile(tmp);
        Format(err, errLen, "表里没有认出任何受管键，拒绝写（可能换了格式）");
        return false;
    }

    char bak[PLATFORM_MAX_PATH];
    Format(bak, sizeof(bak), "%s.bak", path);
    if (FileExists(bak))
        DeleteFile(bak);
    if (!RenameFile(bak, path))
    {
        DeleteFile(tmp);
        Format(err, errLen, "cannot move %s aside", path);
        return false;
    }
    if (!RenameFile(path, tmp))
    {
        if (FileExists(bak))
            RenameFile(path, bak);
        DeleteFile(tmp);
        Format(err, errLen, "cannot move %s into place", path);
        return false;
    }
    return true;
}

/* ---- chat input ---------------------------------------------------------- */

void CS2U_WeaponClearInput(int client)
{
    if (client < 0 || client > MaxClients)
        return;
    g_bWpnInput[client] = false;
    g_iWpnInput[client] = 0;
    g_iWpnInputTable[client] = CS2U_WPN_TBL_CS2;
    g_fWpnInputAt[client] = 0.0;
}

void CS2U_WeaponBeginInput(int client, int idx, int table = CS2U_WPN_TBL_CS2)
{
    if (idx < 0 || idx >= CS2U_WEAPON_COUNT)
        return;

    CS2U_WeaponRefresh(table);
    g_bWpnInput[client] = true;
    g_iWpnInput[client] = idx;
    g_iWpnInputTable[client] = table;
    g_fWpnInputAt[client] = GetGameTime();

    CS2U_Reply(client, "修改「%s」（%s，%s 表）：当前 %.0f u/s",
               g_sWpnLabel[idx], g_sWpnClass[idx],
               table == CS2U_WPN_TBL_CS16 ? "cs1.6" : "cs2",
               CS2U_WeaponSpeed(idx, table));
    CS2U_Reply(client, "在聊天栏直接输入新速度（%.0f–%.0f），%.0f 秒内有效；输入「取消」放弃。",
               CS2U_WEAPON_MIN_SPEED, CS2U_WEAPON_MAX_SPEED, CS2U_WEAPON_INPUT_TIMEOUT);
}

/**
 * Consume a chat line when this client is in input mode.  Returns true when the
 * message was ours and must NOT reach the other players.
 */
bool CS2U_WeaponHandleInput(int client, const char[] text)
{
    if (client < 1 || client > MaxClients)
        return false;
    if (!g_bWpnInput[client])
        return false;

    /* P2-15: re-check the permission on every keystroke, not only when the input mode
     * was entered. The window is short (CS2U_WEAPON_INPUT_TIMEOUT) but for its duration
     * a demoted admin could still write a speed value; the check is one flag lookup. */
    if (!CS2U_AuthCheck(client, "weapons"))
    {
        CS2U_WeaponClearInput(client);
        CS2U_Reply(client, "权限不足：本页需要更高权限。");
        return true;
    }

    if (GetGameTime() - g_fWpnInputAt[client] > CS2U_WEAPON_INPUT_TIMEOUT)
    {
        CS2U_WeaponClearInput(client);
        return false;   /* expired: let the line behave like a normal say */
    }

    char work[64];
    strcopy(work, sizeof(work), text);
    TrimString(work);

    if (StrEqual(work, "取消", false) || StrEqual(work, "cancel", false) || StrEqual(work, "q", false))
    {
        CS2U_WeaponClearInput(client);
        CS2U_Reply(client, "已取消，数值未改动。");
        return true;
    }

    if (!CS2U_IsNumericString(work))
    {
        CS2U_Reply(client, "「%s」不是数字：请直接输入 %.0f–%.0f，或输入「取消」。",
                   work, CS2U_WEAPON_MIN_SPEED, CS2U_WEAPON_MAX_SPEED);
        return true;
    }

    float speed = StringToFloat(work);
    if (speed < CS2U_WEAPON_MIN_SPEED || speed > CS2U_WEAPON_MAX_SPEED)
    {
        CS2U_Reply(client, "%.0f 超出范围 %.0f–%.0f；数值未改动，可重新输入或输入「取消」。",
                   speed, CS2U_WEAPON_MIN_SPEED, CS2U_WEAPON_MAX_SPEED);
        return true;
    }

    int idx = g_iWpnInput[client];
    int table = g_iWpnInputTable[client];
    char msg[256];
    bool ok = CS2U_WeaponSet(idx, speed, msg, sizeof(msg), table);
    CS2U_WeaponClearInput(client);
    if (ok)
    {
        CS2U_Reply(client, "%s", msg);
        CS2U_ActionLog("weapon-speed class=%s value=%.3f by=%d",
                       g_sWpnClass[idx], speed, client);
    }
    else
    {
        CS2U_Reply(client, "%s", msg);
    }

    /* Reopen the page the operator was looking at so the new number is visible
     * without typing !cs2u again. */
    if (table == CS2U_WPN_TBL_CS16)
        CS2U_MenuCs16Weapon(client, 0);
    else
        CS2U_MenuWeapon(client, 0);
    return true;
}

/* ---- console surface ----------------------------------------------------- */

void CS2U_WeaponPrintTable(int client, int table = CS2U_WPN_TBL_CS2)
{
    CS2U_WeaponRefresh(table);
    CS2U_Reply(client, "武器速度表 / weapon speeds（%s 表，u/s，* = 已改）：",
               table == CS2U_WPN_TBL_CS16 ? "cs1.6" : "cs2");
    for (int i = 0; i < CS2U_WEAPON_COUNT; i++)
    {
        float cur = CS2U_WeaponSpeed(i, table);
        bool changed = FloatAbs(cur - CS2U_WeaponDefault(i, table)) > 0.0005;
        CS2U_Reply(client, "  %2d. %-24s %-22s %6.0f%s",
                   i, g_sWpnClass[i], g_sWpnLabel[i], cur, changed ? " *" : "");
    }
    CS2U_Reply(client, "改：sm_cs2u_weapons [cs16] <序号|类名> <速度>；恢复：sm_cs2u_weapons [cs16] reset");
}

public Action Cmd_Weapons(int client, int args)
{
    if (!CS2U_IsEnabled())
    {
        CS2U_Reply(client, "Management layer is disabled (cs2u_enable 0).");
        return Plugin_Handled;
    }
    if (!CS2U_AuthCheck(client, "weapons"))
        return Plugin_Handled;

    /* 1.0.50: an optional leading `cs16` picks the table, so both files are reachable
     * from RCON without a menu.  The old single-table spelling still works and still
     * means the cs2 table. */
    int table = CS2U_WPN_TBL_CS2;
    int first = 1;
    char lead[16];
    GetCmdArg(1, lead, sizeof(lead));
    if (StrEqual(lead, "cs16", false))
    {
        table = CS2U_WPN_TBL_CS16;
        first = 2;
    }

    if (args < first)
    {
        CS2U_WeaponPrintTable(client, table);
        return Plugin_Handled;
    }

    char token[64];
    GetCmdArg(first, token, sizeof(token));

    if (StrEqual(token, "reset", false))
    {
        char msg[192];
        CS2U_WeaponResetAll(msg, sizeof(msg), table);
        CS2U_Reply(client, "%s", msg);
        CS2U_ActionLog("weapon-speed reset by=%d", client);
        return Plugin_Handled;
    }

    int idx = CS2U_WeaponFind(token);
    if (idx < 0)
    {
        CS2U_Reply(client, "未知武器 '%s'；sm_cs2u_weapons 列出全部。", token);
        return Plugin_Handled;
    }
    if (args <= first)
    {
        CS2U_Reply(client, "%d %s（%s，%s 表）= %.0f u/s",
                   idx, g_sWpnClass[idx], g_sWpnLabel[idx],
                   table == CS2U_WPN_TBL_CS16 ? "cs1.6" : "cs2",
                   CS2U_WeaponSpeed(idx, table));
        return Plugin_Handled;
    }

    char arg[32];
    GetCmdArg(first + 1, arg, sizeof(arg));
    if (!CS2U_IsNumericString(arg))
    {
        CS2U_Reply(client, "'%s' 不是数字。", arg);
        return Plugin_Handled;
    }

    char msg[256];
    bool ok = CS2U_WeaponSet(idx, StringToFloat(arg), msg, sizeof(msg), table);
    CS2U_Reply(client, "%s", msg);
    if (ok)
        CS2U_ActionLog("weapon-speed class=%s value=%s by=%d", g_sWpnClass[idx], arg, client);
    return Plugin_Handled;
}
