/**
 * cs2u_layers.sp -- the per-layer availability table (1.0.37).
 *
 * WHY THIS FILE EXISTS (docs\48 section 4, docs\41 section 9)
 *
 * The plugin is one smx built from five layers.  Until now the only way to learn
 * that a layer was not running was to read a dozen unrelated status lines and
 * infer it: "movement: enable=0" tells you the switch, not whether the hook armed;
 * "feel: active=0" tells you it is off, not that a signature failed to resolve;
 * "cs16: available=0" tells you nothing about whether the cause is the cvar, the
 * physics build flag, or a client sitting in FAILSAFE.
 *
 * That mattered for two concrete jobs, and it is why the table lives in its own
 * file rather than as three more lines inside CS2U_PrintStatus:
 *
 *   1. OPERATIONS.  "Why is nothing happening?" has one answer per layer, and it
 *      has to name the cause, not the symptom.  A layer that is loaded but inert
 *      (feels on, no weapons mapped; movement on, neither speed channel enabled)
 *      is a third state, not a variant of "on".
 *   2. THE SPLIT.  The single-smx structure refuses to load WITHOUT DHooks, and
 *      takes the feel layer with it even though feel needs no detour at all --
 *      stated at length in cs2unified.sp's AskPluginLoad2.  Removing that blast
 *      radius (option "C") requires knowing, per layer, WHICH dependency decides
 *      whether it can exist.  That is the `needs` column below.  It is the
 *      contract the split has to preserve, written where the compiler keeps it
 *      honest instead of in a document nobody re-reads.
 *
 * WHAT THIS FILE DOES NOT DO
 *
 * It does not own any switch, hook or state.  Every probe reads a source of truth
 * that already existed (a layer's own enable cvar, its own ready flag, its own
 * signature-error buffer) and reports it.  Adding a state here that the layer
 * itself does not maintain would create a second truth, which is how status
 * commands start lying.
 *
 * WHY THE STATE IS THREE-VALUED
 *
 * A boolean cannot say "DHooks is loaded and detours are installed, but the
 * feature query answers `unknown` at this point in the load" -- which is exactly
 * the measured 2026-12-10 shape (docs\43 section 4): a server with DHooks
 * 1.12 answered non-available from AskPluginLoad2 and worked anyway.  Calling
 * that "on" hides a real risk; calling it "off" is false.  `degraded` is for
 * "running, but something about it is unproven or partially inert", and every
 * degraded state carries its own why token so it stays machine-checkable.
 *
 * The both-directions rule from docs\48 section 5 applies to this table too: a
 * status block that can only say "on" is not evidence of anything.  Every `why`
 * token below is reachable by setting one cvar or removing one file, and the
 * acceptance for this version walks at least one of them (docs\49).
 */

#define CS2U_LAYER_NAME_LEN   14
#define CS2U_LAYER_NEEDS_LEN  12
#define CS2U_LAYER_DETAIL_LEN 56

/* Layer identity, in print order.  The gate comes first because every other row
 * is conditional on it: with DHooks absent this table is unreachable (the smx
 * refuses to load), so dhooks is the row that explains a load that never
 * happened -- see CS2U_LayersLog() and the refusal log in cs2unified.sp. */
enum
{
    CS2U_LAYER_DHOOKS = 0,
    CS2U_LAYER_FEEL,
    CS2U_LAYER_MOVEMENT,
    CS2U_LAYER_CS16,
    CS2U_LAYER_MANAGEMENT,
    CS2U_LAYER_COUNT
};

enum
{
    CS2L_DEAD = 0,   /* cannot work in this build / this configuration */
    CS2L_LIVE,       /* every gate it needs is open */
    CS2L_DEGRADED    /* working, but unproven or partially inert */
};

/* Closed set on purpose: a free-text reason cannot be asserted on, and "why is
 * this layer down" is the one question this table exists to answer without a
 * human reading a log.  docs\49 acceptance greps these tokens. */
enum
{
    CS2U_WHY_NONE = 0,
    CS2U_WHY_CVAR_OFF,      /* the layer's own master switch is 0 */
    CS2U_WHY_DEP_MISSING,   /* a hard dependency is absent (extension / build flag) */
    CS2U_WHY_HOOK_UNARMED,  /* hooks or signature detours did not install */
    CS2U_WHY_SIGNATURE,     /* gamedata resolved to an error (see sm_cs2u_status) */
    CS2U_WHY_FAILSAFE,      /* at least one client is in the terminal state */
    CS2U_WHY_CONFIG,        /* a config it depends on did not load */
    CS2U_WHY_INERT,         /* enabled and hooked, but no channel is active */
    CS2U_WHY_UNVERIFIED     /* running; the dependency answer is not authoritative */
};

char g_sLayerName[CS2U_LAYER_COUNT][CS2U_LAYER_NAME_LEN];
char g_sLayerNeeds[CS2U_LAYER_COUNT][CS2U_LAYER_NEEDS_LEN];
char g_sLayerDetail[CS2U_LAYER_COUNT][CS2U_LAYER_DETAIL_LEN];
int  g_iLayerState[CS2U_LAYER_COUNT];
int  g_iLayerWhy[CS2U_LAYER_COUNT];

int  g_iLayersLive = 0;
int  g_iLayersDegraded = 0;
int  g_iLayersDead = 0;

/* Switch rather than a lookup table on purpose: a table indexed by the enum goes
 * out of step silently when a value is inserted instead of appended, and the
 * failure mode is an empty field in the one line that was supposed to explain
 * things.  A switch with no matching case yields "unknown", which is visible.
 *
 * Written as an out-parameter pair because this compiler (1.12.0.7210) rejects a
 * `const char[]` return type, and this repository has no string-returning
 * function to copy the idiom from. */
void CS2U_LayerWhyToken(int why, char[] buf, int maxlen)
{
    switch (why)
    {
        case CS2U_WHY_NONE:        strcopy(buf, maxlen, "none");
        case CS2U_WHY_CVAR_OFF:    strcopy(buf, maxlen, "cvar-off");
        case CS2U_WHY_DEP_MISSING: strcopy(buf, maxlen, "dep-missing");
        case CS2U_WHY_HOOK_UNARMED:strcopy(buf, maxlen, "hook-unarmed");
        case CS2U_WHY_SIGNATURE:   strcopy(buf, maxlen, "signature");
        case CS2U_WHY_FAILSAFE:    strcopy(buf, maxlen, "failsafe");
        case CS2U_WHY_CONFIG:      strcopy(buf, maxlen, "config");
        case CS2U_WHY_INERT:       strcopy(buf, maxlen, "inert");
        case CS2U_WHY_UNVERIFIED:  strcopy(buf, maxlen, "unverified");
        default:                   strcopy(buf, maxlen, "unknown");
    }
}

void CS2U_LayerStateToken(int state, char[] buf, int maxlen)
{
    switch (state)
    {
        case CS2L_LIVE:     strcopy(buf, maxlen, "live");
        case CS2L_DEGRADED: strcopy(buf, maxlen, "degraded");
        default:            strcopy(buf, maxlen, "dead");
    }
}

/* Local ConVar read, delegating to the cross-package helper (docs\54 D12).
 *
 * The original note here said this file cannot use CS2U_CvInt because it is
 * included BEFORE cs2u_core.sp -- true, and still true: the shared helper lives
 * in cs2movement_constants.inc, which is included first, not in the management
 * layer.  A registry that depended on the layer it describes could not survive
 * the split; one that depends on a two-line cvar reader can. */
int CS2U_LayerCvInt(const char[] name)
{
    return CS2_CvInt(name);
}

/* FAILSAFE is per client, so the layer is only degraded when a client actually
 * sits in it.  Counting connected clients (not all slots) keeps the number equal
 * to the number of players who are really on native movement against their will. */
int CS2U_LayerCS16Failsafe()
{
    int n = 0;
    for (int i = 1; i <= MaxClients; i++)
    {
        if (IsClientInGame(i) && CS2UE_StateOf(i) == CS16_STATE_FAILSAFE)
            n++;
    }
    return n;
}

void CS2U_LayerSet(int layer, int state, int why, const char[] detail)
{
    g_iLayerState[layer] = state;
    g_iLayerWhy[layer] = why;
    strcopy(g_sLayerDetail[layer], CS2U_LAYER_DETAIL_LEN, detail);
}

/* Declared once per plugin instance (docs\54 D21).  These five names and five
 * `needs` values are compile-time text; re-copying them on every refresh meant
 * ten strcopy calls per status command and per menu page, for strings that
 * cannot change.  `static` survives across calls and resets with the plugin. */
void CS2U_LayersDeclare()
{
    static bool declared = false;
    if (declared)
        return;
    declared = true;

    strcopy(g_sLayerName[CS2U_LAYER_DHOOKS], CS2U_LAYER_NAME_LEN, "dhooks");
    strcopy(g_sLayerName[CS2U_LAYER_FEEL], CS2U_LAYER_NAME_LEN, "feel");
    strcopy(g_sLayerName[CS2U_LAYER_MOVEMENT], CS2U_LAYER_NAME_LEN, "movement");
    strcopy(g_sLayerName[CS2U_LAYER_CS16], CS2U_LAYER_NAME_LEN, "cs16");
    strcopy(g_sLayerName[CS2U_LAYER_MANAGEMENT], CS2U_LAYER_NAME_LEN, "management");

    /* The `needs` column IS the split contract (docs\41 section 9).
     *
     *   dhooks      -- the gate row itself.
     *   feel        -- netprop offsets only (gamedata/l4d2_cs2feel.txt).  It
     *                  installs no detour, so it does NOT need DHooks.  This row
     *                  is the whole reason the split is worth doing: today a
     *                  server without DHooks loses recoil, spread and ballistics
     *                  for no technical reason.
     *   movement    -- SetupMove / CheckParameters / Friction are dynamic detours.
     *   cs16        -- signature detours plus twelve per-slot probes.
     *   management  -- menus, presets, config I/O.  No engine dependency. */
    strcopy(g_sLayerNeeds[CS2U_LAYER_DHOOKS], CS2U_LAYER_NEEDS_LEN, "none");
    strcopy(g_sLayerNeeds[CS2U_LAYER_FEEL], CS2U_LAYER_NEEDS_LEN, "gamedata");
    strcopy(g_sLayerNeeds[CS2U_LAYER_MOVEMENT], CS2U_LAYER_NEEDS_LEN, "dhooks");
    strcopy(g_sLayerNeeds[CS2U_LAYER_CS16], CS2U_LAYER_NEEDS_LEN, "dhooks");
    strcopy(g_sLayerNeeds[CS2U_LAYER_MANAGEMENT], CS2U_LAYER_NEEDS_LEN, "none");
}

/* ---- probes: one per layer, each reading that layer's own truth ---------- */

/* 1.0.42 (stage C, measured 2026-12-11): this row no longer asks
 * GetFeatureStatus, because after the split the asking plugin (cs2unified) does
 * not BIND any DHook native -- and the bed measured the answer flip-flopping by
 * TIME, not by asker: Unknown at AskPluginLoad2, Available at the package's
 * OnPluginStart, Unavailable at this plugin's OnPluginStart, with a bound and
 * an unbound probe reporting IDENTICALLY (tests/fixtures/dhq_bind.sp and
 * dhq_nobind.sp). docs/43 section 4 already knew the load-time answer is not
 * authoritative; the new measurement is that it is not authoritative for an
 * unbound plugin at ALL, so the three-signal probe became a false negative on
 * a server whose detours demonstrably worked.
 *
 * The dependency's authority moved with the consumer: the movement package
 * refuses to load without dhooks.ext (AskPluginLoad2 gate) and refuses on the
 * DHooks 1.x shape (late gate, SetFailState). A loaded package therefore
 * PROVES the extension is present and usable -- so the row is decided by the
 * two facts that cannot lie: is the extension's library here, and did the
 * package come up. The detail keeps the extension flag so the two dead legs
 * (extension absent vs package absent) stay distinguishable from the log line
 * alone. */
void CS2U_LayerProbeDhooks()
{
    bool extLoaded = LibraryExists("dhooks");
    char detail[CS2U_LAYER_DETAIL_LEN];

    if (!extLoaded)
    {
        Format(detail, sizeof(detail), "ext=0 (dhooks.ext absent)");
        CS2U_LayerSet(CS2U_LAYER_DHOOKS, CS2L_DEAD, CS2U_WHY_DEP_MISSING, detail);
        return;
    }
    if (!g_bEngineLink)
    {
        Format(detail, sizeof(detail), "ext=1 package absent (its gates refused)");
        CS2U_LayerSet(CS2U_LAYER_DHOOKS, CS2L_DEAD, CS2U_WHY_DEP_MISSING, detail);
        return;
    }
    Format(detail, sizeof(detail), "ext=1 package up (its dhooks gates passed)");
    CS2U_LayerSet(CS2U_LAYER_DHOOKS, CS2L_LIVE, CS2U_WHY_NONE, detail);
}

void CS2U_LayerProbeFeel()
{
    char detail[CS2U_LAYER_DETAIL_LEN];
    int enable = CS2U_LayerCvInt("cs2feel_enable");

    /* Stage D (docs\54): feel is its own package now, so "absent" is its own
     * dependency row.  It must not read as cvar-off (the switch is irrelevant
     * when nothing is there to flip) nor as a signature failure (no signature
     * was ever checked).  Same rule the dhooks and movement rows follow. */
    if (!g_bFeelLink)
    {
        CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_DEAD, CS2U_WHY_DEP_MISSING,
                      "package cs2feel.smx not loaded");
        return;
    }
    if (enable == 0)
    {
        CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_DEAD, CS2U_WHY_CVAR_OFF, "cs2feel_enable=0");
        return;
    }
    if (!CS2FE_SignaturesValid())
    {
        /* The error text can be longer than one table cell; sm_cs2u_status prints it
         * in full, and the token says which kind of failure to go look for. */
        Format(detail, sizeof(detail), "sig=0 offset=%d (error: see sm_cs2u_status)", CS2FE_SigOffset());
        CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_DEAD, CS2U_WHY_SIGNATURE, detail);
        return;
    }
    if (!CS2FE_IsActive())
    {
        CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_DEAD, CS2U_WHY_HOOK_UNARMED, "sig=1 active=0");
        return;
    }
    int mapped = CS2FE_MappedCount();
    Format(detail, sizeof(detail), "enable=1 sig=1 mapped=%d offset=%d", mapped, CS2FE_SigOffset());
    if (mapped == 0)
    {
        /* Recoil and ballistics run, but spread has no weapon row to look up: the
         * classic "switch is on, effect is invisible" shape. */
        CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_DEGRADED, CS2U_WHY_INERT, detail);
        return;
    }
    CS2U_LayerSet(CS2U_LAYER_FEEL, CS2L_LIVE, CS2U_WHY_NONE, detail);
}

void CS2U_LayerProbeMovement()
{
    char detail[CS2U_LAYER_DETAIL_LEN];
    int enable = CS2U_LayerCvInt("cs2movement_enable");
    int engine = CS2U_LayerCvInt("cs2movement_engine_speed");
    int duck   = CS2U_LayerCvInt("cs2movement_duck_speed");

    /* 1.0.42 (stage C): the package can be absent while this plugin is live.
     * That state must read dep-missing, not cvar-off -- with the package gone
     * the cvars do not exist and the naive path below would report the shipped
     * default as if an operator had turned the layer off. This is the cell
     * docs\49 section 9 called unreachable in the single-smx structure; the
     * split is what makes it testable, and it is stage D's acceptance. */
    if (!g_bEngineLink)
    {
        CS2U_LayerSet(CS2U_LAYER_MOVEMENT, CS2L_DEAD, CS2U_WHY_DEP_MISSING,
                      "package cs2movement.smx not loaded");
        return;
    }
    if (enable == 0)
    {
        CS2U_LayerSet(CS2U_LAYER_MOVEMENT, CS2L_DEAD, CS2U_WHY_CVAR_OFF, "cs2movement_enable=0");
        return;
    }
    if (!CS2UE_CheckParamsReady())
    {
        /* This is the one that costs hours: enable=1 with ready=0 looks identical
         * to "the model does not work" in every downstream line. */
        CS2U_LayerSet(CS2U_LAYER_MOVEMENT, CS2L_DEAD, CS2U_WHY_HOOK_UNARMED, "enable=1 hook=0 (CheckParameters)");
        return;
    }
    Format(detail, sizeof(detail), "enable=1 hook=1 engine=%d duck=%d", engine, duck);
    if (engine == 0 && duck == 0)
    {
        /* apply_global may still be rewriting sv_*; that is the global layer, not
         * a per-player channel, so the row reports inert and says which. */
        CS2U_LayerSet(CS2U_LAYER_MOVEMENT, CS2L_DEGRADED, CS2U_WHY_INERT, detail);
        return;
    }
    CS2U_LayerSet(CS2U_LAYER_MOVEMENT, CS2L_LIVE, CS2U_WHY_NONE, detail);
}

void CS2U_LayerProbeCs16()
{
    char detail[CS2U_LAYER_DETAIL_LEN];
    int enable = CS2U_LayerCvInt("cs16movement_enable");
    int failsafe = CS2U_LayerCS16Failsafe();

    /* D20: `int physics = CS16_PHYSICS_READY;` and its `if (physics == 0)` branch
     * used to sit here.  The macro is 1 in every build this tree produces, so the
     * branch was unreachable and the detail line below hard-coded `physics=1`
     * anyway -- a dead branch that read like a live gate.  The macro stays in
     * cs2movement_constants.inc for the refuse path that names it as a reason. */

    /* 1.0.42 (stage C): cs16 rides the movement package (the licence channel),
     * so a missing package is ITS dependency missing too -- dep-missing, not
     * cvar-off, for the same reason as the movement row above. */
    if (!g_bEngineLink)
    {
        CS2U_LayerSet(CS2U_LAYER_CS16, CS2L_DEAD, CS2U_WHY_DEP_MISSING,
                      "movement package absent (needs=dhooks)");
        return;
    }
    if (enable == 0)
    {
        /* The shipped default: cs1.6 is opt-in per player (models.cfg). */
        CS2U_LayerSet(CS2U_LAYER_CS16, CS2L_DEAD, CS2U_WHY_CVAR_OFF, "cs16movement_enable=0");
        return;
    }
    Format(detail, sizeof(detail), "enable=1 physics=1 failsafe=%d", failsafe);
    if (failsafe > 0)
    {
        CS2U_LayerSet(CS2U_LAYER_CS16, CS2L_DEGRADED, CS2U_WHY_FAILSAFE, detail);
        return;
    }
    CS2U_LayerSet(CS2U_LAYER_CS16, CS2L_LIVE, CS2U_WHY_NONE, detail);
}

void CS2U_LayerProbeManagement()
{
    int enable = CS2U_LayerCvInt("cs2u_enable");

    if (enable == 0)
    {
        CS2U_LayerSet(CS2U_LAYER_MANAGEMENT, CS2L_DEAD, CS2U_WHY_CVAR_OFF, "cs2u_enable=0");
        return;
    }
    if (!g_bUConfigLoaded)
    {
        /* The management layer still answers commands on defaults; what is lost is
         * persistence, so this is degraded and not dead. */
        CS2U_LayerSet(CS2U_LAYER_MANAGEMENT, CS2L_DEGRADED, CS2U_WHY_CONFIG, "enable=1 config=0 (defaults)");
        return;
    }
    CS2U_LayerSet(CS2U_LAYER_MANAGEMENT, CS2L_LIVE, CS2U_WHY_NONE, "enable=1 config=1");
}

/* ---- public surface ----------------------------------------------------- */

void CS2U_LayersRefresh()
{
    CS2U_LayersDeclare();

    CS2U_LayerProbeDhooks();
    CS2U_LayerProbeFeel();
    CS2U_LayerProbeMovement();
    CS2U_LayerProbeCs16();
    CS2U_LayerProbeManagement();

    g_iLayersLive = 0;
    g_iLayersDegraded = 0;
    g_iLayersDead = 0;
    for (int i = 0; i < CS2U_LAYER_COUNT; i++)
    {
        switch (g_iLayerState[i])
        {
            case CS2L_LIVE:
            {
                g_iLayersLive++;
            }
            case CS2L_DEGRADED:
            {
                /* Degraded counts as live: the layer is doing its job.  The
                 * separate count keeps "something is off" visible. */
                g_iLayersLive++;
                g_iLayersDegraded++;
            }
            default:
            {
                g_iLayersDead++;
            }
        }
    }
}

/* "live=4/5 degraded=dhooks dead=cs16" -- one line, stable field order, so both a
 * human and a regex can read it.  A split cannot silently drop a layer: the
 * denominator is CS2U_LAYER_COUNT. */
void CS2U_LayersHead(char[] buf, int maxlen)
{
    char degraded[48];
    char dead[48];
    degraded[0] = '\0';
    dead[0] = '\0';

    for (int i = 0; i < CS2U_LAYER_COUNT; i++)
    {
        if (g_iLayerState[i] == CS2L_DEAD)
        {
            if (dead[0] != '\0') StrCat(dead, sizeof(dead), ",");
            StrCat(dead, sizeof(dead), g_sLayerName[i]);
        }
        else if (g_iLayerState[i] == CS2L_DEGRADED)
        {
            if (degraded[0] != '\0') StrCat(degraded, sizeof(degraded), ",");
            StrCat(degraded, sizeof(degraded), g_sLayerName[i]);
        }
    }

    Format(buf, maxlen, "layers: live=%d/%d degraded=%s dead=%s",
           g_iLayersLive, CS2U_LAYER_COUNT,
           degraded[0] != '\0' ? degraded : "-",
           dead[0] != '\0' ? dead : "-");
}

/* "layer movement: live why=none needs=dhooks (enable=1 hook=1 engine=1 duck=1)" */
void CS2U_LayersLine(int layer, char[] buf, int maxlen)
{
    char state[12];
    char why[16];
    CS2U_LayerStateToken(g_iLayerState[layer], state, sizeof(state));
    CS2U_LayerWhyToken(g_iLayerWhy[layer], why, sizeof(why));

    Format(buf, maxlen, "layer %s: %s why=%s needs=%s (%s)",
           g_sLayerName[layer], state, why, g_sLayerNeeds[layer],
           g_sLayerDetail[layer]);
}

/* Cached, no refresh: the menu asks this while it is building rows, and a refresh
 * per row would mean a ConVar sweep plus a MaxClients scan per line.  The caller
 * that opens a page refreshes once, then reads as many times as it likes -- see
 * CS2U_MenuMove / CS2U_MenuLocal.  Degraded counts as live on purpose: the layer is working, it is
 * the *knobs* that still apply. */
bool CS2U_LayerIsLive(int layer)
{
    return g_iLayerState[layer] != CS2L_DEAD;
}

/* One boot line, plus a line for every layer that is NOT live.
 *
 * Deliberately quiet on a healthy server: four "live" rows at every map change
 * would train the reader to skip the block, which is the failure mode docs\47
 * section 5 describes for status output in general.  The summary line always
 * prints, so "which build loaded and with what" is answerable from the log alone
 * even when nothing is wrong. */
void CS2U_LayersLog()
{
    char head[160];
    char line[224];

    CS2U_LayersHead(head, sizeof(head));
    LogMessage("LAYERS-BOOT %s", head);

    for (int i = 0; i < CS2U_LAYER_COUNT; i++)
    {
        if (g_iLayerState[i] == CS2L_LIVE) continue;
        CS2U_LayersLine(i, line, sizeof(line));
        LogMessage("LAYERS-BOOT %s", line);
    }
}
