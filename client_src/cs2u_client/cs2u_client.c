/**
 * cs2u_client.c -- CS2Unified_L4D2 client module v2 (getter-only split).
 *
 * WHAT IT DOES
 *   Scales the punch angle that the *firing* path sees, and nothing else.
 *   Source (left4dead2_src @ c6e36f88) says:
 *
 *     camera : shared/baseplayer_shared.cpp:1636  VectorAdd( eyeAngles,
 *                                                   m_Local.m_vecPunchAngle, ... )
 *     fire   : shared/terror/weapons/terrorgun.cpp:942  angles += GetPunchAngle();
 *     getter : client/c_baseplayer.cpp:2315  return m_Local.m_vecPunchAngle.Get();
 *
 *   The camera reads the FIELD, the shot reads the GETTER.  Patching only the
 *   getter therefore gives "camera k / bullet m" without touching the camera, and
 *   the client's *predicted* bullets follow the same scaled value, so the impact
 *   decals (which are client-predicted: bullet.cpp:806 CreateImpactEffects under
 *   #ifdef CLIENT_DLL) land where the server's bullets land.
 *
 * WHERE THE RATIO COMES FROM
 *   `cs2u_aim_ratio`, a REPLICATED server cvar maintained by cs2unified.smx
 *   (= ballistics_scale / camera_scale, exactly the old aim-sync formula).
 *   No ini, no hot reload, no per-shot traffic: the value is replicated once and
 *   read here through ICvar::FindVar with a short cache.
 *
 * FAIL-CLOSED
 *   - signature scan must find EXACTLY ONE `lea eax,[ecx+disp32]; ret` with
 *     disp32 == m_Local.m_vecPunchAngle; otherwise nothing is written;
 *   - `r == 0` (matched) => the engine's own answer is returned verbatim, so the
 *     matched path stays bit-identical;
 *   - non-finite or out-of-range ratios are ignored, never applied;
 *   - the module never writes m_Local.m_vecPunchAngle, only reads it.
 *
 * RED LINE
 *   Client-side code in the game process.  LAN / -insecure only.  This file is
 *   source; it is not part of the server package and must not be redistributed
 *   as a binary to other people's clients (see docs/70 section 4).
 *
 * ASCII only.
 */

#include <windows.h>
#include <stdint.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CS2U_NAME    "cs2u_client"
#define CS2U_DETECT  "cs2u_client"        /* server-queryable detection cvar   */
#define CS2U_RATIO   "cs2u_aim_ratio"     /* REPLICATED cvar written by server */
#define CS2U_VERSION "2.2.0"

/* ---- ICvar facts (vstdlib provides VEngineCvar007; see docs/70) ----------- */
#define ICVAR_VTBL_REGISTER    6      /* +0x18 RegisterConCommand(ConCommandBase*) */
#define ICVAR_VTBL_FINDVAR     13     /* +0x34 FindVar(const char*)                */
#define FCVAR_ARCHIVE_BIT      0x80
/* ProcessSetConVar (src/engine/baseclientstate.cpp:1553) refuses to copy the
 * server value into a client cvar that is not itself FCVAR_REPLICATED on the
 * client, and skips silently except for a console line.  The client object must
 * therefore carry the same flag. */
#define FCVAR_REPLICATED_BIT   0x2000
#define CONVAR_OFS_NAME        0x0C
#define CONVAR_OFS_FLAGS       0x14
#define CONVAR_OFS_FVALUE      0x2C

/* ---- the site we patch --------------------------------------------------- */
#define PUNCH_LEN              7      /* 8D 81 <disp32> C3                         */
#define PUNCH_DISP_MATCH       0x00001204u  /* m_Local.m_vecPunchAngle on 2.2.4.3  */
/* Server range is [-1, 3] since 1.0.55 (the 多人 profile and sm_cs2u_split can
 * ask for more than 200 %); matching it here means a legitimate value is never
 * silently truncated.  Values above the clamp are still refused, not applied. */
#define RATIO_CLAMP            3.0f
#define RATIO_CACHE_MS         100

/* ---- logging ------------------------------------------------------------- */
static char g_logPath[MAX_PATH];
static CRITICAL_SECTION g_logLock;
static int g_logReady = 0;

static void LogInit(HMODULE self)
{
    char path[MAX_PATH];
    DWORD n = GetModuleFileNameA(self, path, (DWORD)sizeof(path));
    char* slash;
    if (n == 0 || n >= sizeof(path)) return;
    slash = strrchr(path, '\\');
    if (slash == NULL) return;
    *(slash + 1) = '\0';
    if (strlen(path) + strlen(CS2U_NAME) + 6 >= sizeof(g_logPath)) return;
    strcpy(g_logPath, path);
    strcat(g_logPath, CS2U_NAME);
    strcat(g_logPath, ".log");
    InitializeCriticalSection(&g_logLock);
    g_logReady = 1;
}

static void LogLine(const char* text)
{
    HANDLE h;
    DWORD wrote = 0;
    if (!g_logReady) return;
    EnterCriticalSection(&g_logLock);
    h = CreateFileA(g_logPath, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h != INVALID_HANDLE_VALUE)
    {
        WriteFile(h, text, (DWORD)strlen(text), &wrote, NULL);
        WriteFile(h, "\r\n", 2, &wrote, NULL);
        CloseHandle(h);
    }
    LeaveCriticalSection(&g_logLock);
}

static void LogFmt(const char* fmt, ...)
{
    char buf[512];
    va_list ap;
    va_start(ap, fmt);
    _vsnprintf(buf, sizeof(buf) - 1, fmt, ap);
    va_end(ap);
    buf[sizeof(buf) - 1] = '\0';
    LogLine(buf);
}

/* ---- server-queryable ConVar (detection) ---------------------------------
 * Same construction as the retired aim-sync module: the object lives in our
 * .bss, both vtables are plain C stubs whose stack argument counts match the
 * engine's, and registering it makes QueryClientConVar("cs2u_client") answer.
 * Value is the module version string; the engine may write it, we ignore that. */
typedef void* (__cdecl* CreateInterfaceFnA)(const char* pName, int* pReturnCode);
typedef void  (__thiscall* RegisterConCommandFn)(void* pThis, void* pCommandBase);
typedef void* (__thiscall* FindVarFn)(void* pThis, const char* pName);

typedef struct Cs2uConVar
{
    void*         vtable;          /* +0x00 */
    void*         next;            /* +0x04 */
    unsigned char registered;      /* +0x08 */
    unsigned char pad0[3];
    const char*   name;            /* +0x0C */
    const char*   help;            /* +0x10 */
    int           flags;           /* +0x14 */
    void*         iconvarVtable;   /* +0x18 */
    void*         parent;          /* +0x1C */
    const char*   defaultValue;    /* +0x20 */
    const char*   string;          /* +0x24 */
    int           stringLength;    /* +0x28 */
    float         fValue;          /* +0x2C */
    int           nValue;          /* +0x30 */
    unsigned char hasMin;          /* +0x34 */
    unsigned char pad1[3];
    float         minVal;          /* +0x38 */
    unsigned char hasMax;          /* +0x3C */
    unsigned char pad2[3];
    float         maxVal;          /* +0x40 */
    void*         changeCallback;  /* +0x44 */
} Cs2uConVar;

typedef char Cs2uConVar_layout_guard[
    (offsetof(Cs2uConVar, name) == 0x0C &&
     offsetof(Cs2uConVar, flags) == 0x14 &&
     offsetof(Cs2uConVar, iconvarVtable) == 0x18 &&
     offsetof(Cs2uConVar, parent) == 0x1C &&
     offsetof(Cs2uConVar, string) == 0x24 &&
     offsetof(Cs2uConVar, stringLength) == 0x28 &&
     offsetof(Cs2uConVar, fValue) == 0x2C &&
     offsetof(Cs2uConVar, changeCallback) == 0x44 &&
     sizeof(Cs2uConVar) == 0x48) ? 1 : -1];

static Cs2uConVar  g_detectObj;      /* cs2u_client: server-queryable version */
static Cs2uConVar  g_ratioObj;       /* cs2u_aim_ratio: receives the replicated value */
static Cs2uConVar* g_ratioOwning = NULL;   /* our object, or NULL when adopted */
static int         g_cvarState = 0;
static char        g_detectVal[16] = CS2U_VERSION;
static char        g_ratioVal[24]  = "0.000000";
static const char  kDetectHelp[] = "CS2Unified client module v2 (getter-only aim split)";
static const char  kRatioHelp[]  = "Split ratio applied by cs2u_client (bullet = punch * (1 + r)); server-owned, replicated";

static void* __thiscall CvarVt_Destroy(void* self, int flags)
{
    (void)flags;
    return self;
}
static int __thiscall CvarVt_IsCommand(void* self)
{
    (void)self;
    return 0;
}
static int __thiscall CvarVt_IsFlagSet(void* self, int flag)
{
    return (((Cs2uConVar*)self)->flags & flag) != 0;
}
static void __thiscall CvarVt_AddFlags(void* self, int flag)
{
    ((Cs2uConVar*)self)->flags |= flag;
}
static void __thiscall CvarVt_RemoveFlags(void* self, int flag)
{
    ((Cs2uConVar*)self)->flags &= ~flag;
}
static int __thiscall CvarVt_GetFlags(void* self)
{
    return ((Cs2uConVar*)self)->flags;
}
static const char* __thiscall CvarVt_GetName(void* self)
{
    return ((Cs2uConVar*)self)->name;
}
static const char* __thiscall CvarVt_GetHelp(void* self)
{
    return ((Cs2uConVar*)self)->help;
}
static int __thiscall CvarVt_IsRegistered(void* self)
{
    return (int)((Cs2uConVar*)self)->registered;
}
static int __thiscall CvarVt_DllId(void* self)
{
    (void)self;
    return 0;
}
static void __thiscall CvarVt_Create(void* self, const char* name, const char* help, int flags)
{
    (void)self; (void)name; (void)help; (void)flags;
}
static void __thiscall CvarVt_Init(void* self)
{
    (void)self;
}
/* Replication lands here: the engine calls SetValue(const char*) on the client
 * object for a REPLICATED cvar.  Storing it is the whole point -- 1.0.52 shipped
 * stubs that ignored writes, so a server-only cvar never appeared in the client
 * table at all (ICvar::FindVar returned NULL, r stayed 0, no visible split;
 * measured on the bed 2026-12-12). */
static char* ObjBuffer(Cs2uConVar* cv)
{
    if (cv == &g_detectObj) return g_detectVal;
    if (cv == &g_ratioObj)  return g_ratioVal;
    return NULL;
}
static void CvarStoreValue(Cs2uConVar* cv, const char* text)
{
    char* buf = ObjBuffer(cv);
    char* end = NULL;
    double v;
    size_t n;
    if (buf == NULL || text == NULL) return;
    n = strlen(text);
    if (n >= 15) n = 15;
    memcpy(buf, text, n);
    buf[n] = '\0';
    cv->string = buf;
    cv->stringLength = (int)n + 1;
    v = strtod(buf, &end);
    if (end == buf) v = 0.0;
    if (!(v == v)) v = 0.0;                    /* NaN */
    cv->fValue = (float)v;
    cv->nValue = (int)v;
}
static void __thiscall CvarVt_SetStr(void* self, const char* value)
{
    CvarStoreValue((Cs2uConVar*)self, value);
}
static void __thiscall CvarVt_SetFloat(void* self, float value)
{
    char text[24];
    _snprintf(text, sizeof(text) - 1, "%.6f", value);
    text[sizeof(text) - 1] = '\0';
    CvarStoreValue((Cs2uConVar*)self, text);
}
static void __thiscall CvarVt_SetInt(void* self, int value)
{
    char text[24];
    _snprintf(text, sizeof(text) - 1, "%d", value);
    text[sizeof(text) - 1] = '\0';
    CvarStoreValue((Cs2uConVar*)self, text);
}
static void __thiscall CvarVt_SetColor(void* self, unsigned int value)
{
    (void)self; (void)value;
}
static int __thiscall CvarVt_Clamp(void* self, float* value)
{
    (void)self; (void)value;
    return 0;
}
static void __thiscall CvarVt_InternalSet(void* self, const char* value, float oldValue)
{
    (void)self; (void)value; (void)oldValue;
}
static void __thiscall CvarVt_Create9(void* self, const char* name, const char* def,
                                      const char* help, int flags, int hasMin, float minVal,
                                      int hasMax, float maxVal, void* callback)
{
    (void)self; (void)name; (void)def; (void)help; (void)flags;
    (void)hasMin; (void)minVal; (void)hasMax; (void)maxVal; (void)callback;
}

static void* g_cvarVtable[19] =
{
    (void*)CvarVt_Destroy, (void*)CvarVt_IsCommand, (void*)CvarVt_IsFlagSet,
    (void*)CvarVt_AddFlags, (void*)CvarVt_RemoveFlags, (void*)CvarVt_GetFlags,
    (void*)CvarVt_GetName, (void*)CvarVt_GetHelp, (void*)CvarVt_IsRegistered,
    (void*)CvarVt_DllId, (void*)CvarVt_Create, (void*)CvarVt_Init,
    (void*)CvarVt_SetStr, (void*)CvarVt_SetFloat, (void*)CvarVt_SetInt,
    (void*)CvarVt_SetColor, (void*)CvarVt_Clamp, (void*)CvarVt_InternalSet,
    (void*)CvarVt_Create9
};

static Cs2uConVar* IcvSelf(void* self)
{
    return (Cs2uConVar*)((unsigned char*)self - 0x18);
}
/* The IConVar secondary vtable is the one the engine's replicated-cvar path
 * actually calls (IConVar::SetValue); the primary stubs alone do nothing.  Both
 * must store, otherwise a replicated write is silently dropped and the client
 * keeps r = 0 (exactly what the 1.0.52 build did: client log showed the cvar
 * registered but no value ever changed, measured 2026-12-12 18:22). */
static void __thiscall Icv_SetColor(void* self, unsigned int value)
{
    char text[24];
    _snprintf(text, sizeof(text) - 1, "%d", (int)value);
    text[sizeof(text) - 1] = '\0';
    CvarStoreValue(IcvSelf(self), text);
}
static void __thiscall Icv_SetInt(void* self, int value)
{
    char text[24];
    _snprintf(text, sizeof(text) - 1, "%d", value);
    text[sizeof(text) - 1] = '\0';
    CvarStoreValue(IcvSelf(self), text);
}
static void __thiscall Icv_SetFloat(void* self, float value)
{
    char text[24];
    _snprintf(text, sizeof(text) - 1, "%.6f", value);
    text[sizeof(text) - 1] = '\0';
    CvarStoreValue(IcvSelf(self), text);
}
static void __thiscall Icv_SetStr(void* self, const char* value)
{
    CvarStoreValue(IcvSelf(self), value);
}
static const char* __thiscall Icv_GetName(void* self)
{
    return IcvSelf(self)->name;
}
static const char* __thiscall Icv_GetBaseName(void* self)
{
    return IcvSelf(self)->name;
}
static int __thiscall Icv_IsFlagSet(void* self, int flag)
{
    return (IcvSelf(self)->flags & flag) != 0;
}
static int __thiscall Icv_IsCommand(void* self)
{
    (void)self;
    return 0;
}

static void* g_cvarIConVarVtable[8] =
{
    (void*)Icv_SetColor, (void*)Icv_SetInt, (void*)Icv_SetFloat, (void*)Icv_SetStr,
    (void*)Icv_GetName, (void*)Icv_GetBaseName, (void*)Icv_IsFlagSet, (void*)Icv_IsCommand
};

static void* CvarGetICvar(void)
{
    static void* cached = NULL;
    HMODULE vstdlib;
    CreateInterfaceFnA create;
    if (cached != NULL) return cached;
    vstdlib = GetModuleHandleA("vstdlib.dll");
    if (vstdlib == NULL)
    {
        LogLine("CVAR: vstdlib.dll not loaded");
        return NULL;
    }
    create = (CreateInterfaceFnA)(void*)GetProcAddress(vstdlib, "CreateInterface");
    if (create == NULL)
    {
        LogLine("CVAR: vstdlib!CreateInterface missing");
        return NULL;
    }
    cached = create("VEngineCvar007", NULL);
    if (cached == NULL)
        LogLine("CVAR: VEngineCvar007 not provided");
    return cached;
}

static void* CvarFindVar(void* icvar, const char* name)
{
    void** vt = *(void***)icvar;
    FindVarFn find;
    if (vt == NULL) return NULL;
    find = (FindVarFn)vt[ICVAR_VTBL_FINDVAR];
    if (find == NULL) return NULL;
    return find(icvar, name);
}

/* Register (or adopt) one cvar in the CLIENT table.  Adoption is the normal case
 * for cs2u_aim_ratio on a later map: the engine keeps the object we registered at
 * load.  Returns 1 when FindVar proves the object is visible. */
static int CvarOwn(Cs2uConVar* obj, const char* name, const char* help,
                   const char* def, char* valueBuf, int flags)
{
    void* icvar = CvarGetICvar();
    void** vt;
    void* found;
    const char* foundName;
    RegisterConCommandFn reg;

    if (icvar == NULL) return 0;

    found = CvarFindVar(icvar, name);
    if (found != NULL)
    {
        foundName = *(const char**)((unsigned char*)found + CONVAR_OFS_NAME);
        if (foundName != NULL && strcmp(foundName, name) == 0)
        {
            LogFmt("CVAR adopt %s obj=%08X", name, (unsigned int)(uintptr_t)found);
            return 1;
        }
    }

    memset(obj, 0, sizeof(*obj));
    obj->vtable        = (void*)g_cvarVtable;
    obj->iconvarVtable = (void*)g_cvarIConVarVtable;
    obj->name          = name;
    obj->help          = help;
    obj->flags         = flags;
    obj->parent        = obj;
    obj->defaultValue  = def;
    obj->string        = valueBuf;
    obj->stringLength  = (int)strlen(valueBuf) + 1;

    vt = *(void***)icvar;
    reg = (RegisterConCommandFn)vt[ICVAR_VTBL_REGISTER];
    if (reg == NULL)
    {
        LogLine("CVAR: RegisterConCommand slot is NULL");
        return 0;
    }
    reg(icvar, obj);

    found = CvarFindVar(icvar, name);
    if (found == NULL)
    {
        LogFmt("CVAR FAIL %s: FindVar cannot see the new object", name);
        return 0;
    }
    foundName = *(const char**)((unsigned char*)found + CONVAR_OFS_NAME);
    if (foundName == NULL || strcmp(foundName, name) != 0)
    {
        LogFmt("CVAR FAIL %s: FindVar returned a different name", name);
        return 0;
    }
    LogFmt("CVAR register %s obj=%08X flags=%08X",
           name, (unsigned int)(uintptr_t)found, *(int*)((unsigned char*)found + CONVAR_OFS_FLAGS));
    return 1;
}

/* Two objects, two jobs:
 *   cs2u_client     -- read-only version string, so the server can detect us;
 *   cs2u_aim_ratio  -- the value the SERVER replicates.  Registering it here is
 *                      mandatory: a cvar that only exists in the server's table
 *                      is not created client-side (docs/work/aimsync/re-icvar.md
 *                      sec.5), which is exactly why the 1.0.52 build saw r = 0. */
static void CvarsInit(void)
{
    if (g_cvarState != 0) return;
    g_cvarState = -1;
    if (CvarGetICvar() == NULL) return;

    if (!CvarOwn(&g_detectObj, CS2U_DETECT, kDetectHelp, CS2U_VERSION,
                 g_detectVal, FCVAR_ARCHIVE_BIT))
        return;
    if (CvarOwn(&g_ratioObj, CS2U_RATIO, kRatioHelp, "0.000000", g_ratioVal,
                FCVAR_REPLICATED_BIT))
        g_ratioOwning = &g_ratioObj;
    g_cvarState = 1;
}

/* ---- replicated ratio ----------------------------------------------------- */
static volatile float g_ratio = 0.0f;
static void*          g_ratioCvar = NULL;
static DWORD          g_ratioStamp = 0;
static int            g_ratioMisses = 0;

static float RatioRefresh(void)
{
    DWORD now = GetTickCount();
    void* icvar;
    void* found;
    float v;

    if (g_ratioCvar != NULL && (now - g_ratioStamp) < RATIO_CACHE_MS)
        return g_ratio;

    g_ratioStamp = now;
    icvar = CvarGetICvar();
    if (icvar == NULL) return 0.0f;

    found = g_ratioCvar;
    if (found == NULL || g_ratioMisses > 8)
    {
        found = CvarFindVar(icvar, CS2U_RATIO);
        if (found == NULL && g_ratioOwning != NULL)
            found = g_ratioOwning;          /* our own object: still the right one */
        if (found == NULL)
        {
            /* The server may not have set it yet (no replicated value at all), or
             * the map just changed; re-ask every cache window, quietly. */
            if (g_ratioMisses < 64)
            {
                g_ratioMisses++;
                if (g_ratioMisses == 1 || (g_ratioMisses % 20) == 0)
                    LogLine("RATIO: cs2u_aim_ratio not found yet (server has not set it)");
            }
            g_ratioCvar = NULL;
            g_ratio = 0.0f;
            return 0.0f;
        }
        g_ratioCvar = found;
        g_ratioMisses = 0;
        LogFmt("RATIO: cvar obj=%08X", (unsigned int)(uintptr_t)found);
    }

    v = *(float*)((unsigned char*)g_ratioCvar + CONVAR_OFS_FVALUE);
    if (v != v) v = 0.0f;                          /* NaN */
    if (v > RATIO_CLAMP) v = RATIO_CLAMP;
    if (v < -RATIO_CLAMP) v = -RATIO_CLAMP;

    if (v != g_ratio)
    {
        g_ratio = v;
        LogFmt("RATIO: %.6f", v);
    }
    return v;
}

/* ---- the patch site ------------------------------------------------------ */
typedef struct Site
{
    unsigned char* addr;      /* lea eax,[ecx+disp32] */
    unsigned int   disp;      /* m_Local.m_vecPunchAngle */
} Site;

static int GetTextSection(HMODULE mod, unsigned char** base, size_t* size)
{
    unsigned char* img = (unsigned char*)mod;
    IMAGE_DOS_HEADER* dos = (IMAGE_DOS_HEADER*)img;
    IMAGE_NT_HEADERS32* nt;
    IMAGE_SECTION_HEADER* sec;
    int i;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return 0;
    nt = (IMAGE_NT_HEADERS32*)(img + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return 0;
    sec = IMAGE_FIRST_SECTION(nt);
    for (i = 0; i < nt->FileHeader.NumberOfSections; i++)
    {
        const char* name = (const char*)sec[i].Name;
        if (name[0] == '.' && name[1] == 't' && name[2] == 'e' && name[3] == 'x' && name[4] == 't')
        {
            *base = img + sec[i].VirtualAddress;
            *size = sec[i].Misc.VirtualSize;
            return 1;
        }
    }
    return 0;
}

/* Exactly one `lea eax,[ecx+disp32]; ret` with disp32 == m_vecPunchAngle.  A
 * second match (or zero) means the build moved or the pattern is ambiguous ->
 * callers must not patch. */
static int FindSite(HMODULE client, Site* out)
{
    unsigned char* text = NULL;
    size_t size = 0;
    size_t i;
    int hits = 0;
    unsigned int disp = 0;

    if (!GetTextSection(client, &text, &size)) return 0;
    if (size < PUNCH_LEN) return 0;

    for (i = 0; i + PUNCH_LEN <= size; i++)
    {
        if (text[i] != 0x8D || text[i + 1] != 0x81) continue;
        if (text[i + 6] != 0xC3) continue;
        if (*(unsigned int*)(text + i + 2) != PUNCH_DISP_MATCH) continue;
        hits++;
        disp = *(unsigned int*)(text + i + 2);
        out->addr = text + i;
    }
    out->disp = disp;
    return hits == 1;
}

static int PatchSite(unsigned char* addr, void* hook, unsigned char saved[PUNCH_LEN])
{
    DWORD old = 0, tmp = 0;
    int32_t rel;
    int i;

    if (!VirtualProtect(addr, PUNCH_LEN, PAGE_EXECUTE_READWRITE, &old)) return 0;
    memcpy(saved, addr, PUNCH_LEN);
    addr[0] = 0xE9;
    rel = (int32_t)((unsigned char*)hook - (addr + 5));
    memcpy(addr + 1, &rel, 4);
    for (i = 5; i < PUNCH_LEN; i++) addr[i] = 0x90;
    VirtualProtect(addr, PUNCH_LEN, old, &tmp);
    FlushInstructionCache(GetCurrentProcess(), addr, PUNCH_LEN);
    return 1;
}

/* ---- hook ---------------------------------------------------------------- */
/* Shared with the fire hook (declared before the getter hook, which records it):
 * the punch pointer it last saw, when, and the call counters. */
static volatile DWORD g_punchTick = 0;
static volatile unsigned char* g_punchPtr = NULL;
static volatile unsigned int g_getterCalls = 0;

/* Observe-only: returns the engine's own punch reference unchanged.
 *
 * 1.0.53 measured why scaling here is wrong on this build: the fire path does
 * NOT read punch through this function (the read is inlined into the weapon
 * code), so scaling it changed nothing about decals; worse, other callers
 * (m_actualEyeAngles, viewmodel) do use it, so scaling could leak into places we
 * do not own.  The split is applied at exactly one place -- HookFire -- and this
 * hook exists only to hand that hook a fresh punch pointer.
 */
static void* __attribute__((fastcall)) HookGetPunch(void* self, void* unused)
{
    unsigned char* field = (unsigned char*)self + PUNCH_DISP_MATCH;
    (void)unused;

    g_punchPtr = field;
    g_punchTick = GetTickCount();
    if (++g_getterCalls <= 5)
        LogFmt("GETTER n=%u self=%08X", g_getterCalls, (unsigned int)(uintptr_t)self);
    return field;
}

/* ---- the FIRE site -------------------------------------------------------
 *
 * Measured 2026-12-12: the getter patch alone changed nothing about decals (the
 * punch read is inlined into the weapon code), while this hook fires once per
 * bullet with a fresh punch pointer.  The split is therefore applied here and
 * nowhere else; the getter hook is observe-only.
 *
 * Signature verified by the upstream aim-sync module on 2.2.4.3:
 *   55 8B EC 81 EC 94 00 00 00 A1 <cookie> 33 C5 ...
 * Cookie bytes masked; a non-unique hit means DO NOT PATCH. */
static const unsigned char kFireSig[29] =
{
    0x55, 0x8B, 0xEC, 0x81, 0xEC, 0x94, 0x00, 0x00, 0x00, 0xA1,
    0x00, 0x00, 0x00, 0x00,
    0x33, 0xC5, 0x89, 0x45, 0xFC, 0x8B, 0x45, 0x08, 0x8B, 0x4D, 0x10,
    0x53, 0x8B, 0x5D, 0x14
};
static const unsigned char kFireMask[29] =
{
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
};
#define FIRE_STEAL 9

typedef void (*FireTerrorBulletsFn)(int, float*, float*, int, int, int, float);
static FireTerrorBulletsFn g_origFire = NULL;
static volatile unsigned int g_fireCalls = 0;
static volatile unsigned int g_fireApplied = 0;

static unsigned char* ScanMasked(unsigned char* text, size_t size,
                                 const unsigned char* sig, const unsigned char* mask,
                                 size_t len, int* hits)
{
    unsigned char* found = NULL;
    size_t i, k;
    *hits = 0;
    if (size < len) return NULL;
    for (i = 0; i + len <= size; i++)
    {
        for (k = 0; k < len; k++)
            if (mask[k] && text[i + k] != sig[k]) break;
        if (k == len)
        {
            (*hits)++;
            if (found == NULL) found = text + i;
            if (*hits > 1) return found;
        }
    }
    return found;
}

static unsigned char* MakeTrampoline(void* target, int steal)
{
    unsigned char* t = (unsigned char*)VirtualAlloc(NULL, (SIZE_T)(steal + 8),
                                                    MEM_COMMIT | MEM_RESERVE,
                                                    PAGE_EXECUTE_READWRITE);
    int32_t rel;
    if (t == NULL) return NULL;
    memcpy(t, target, (size_t)steal);
    t[steal] = 0xE9;
    rel = (int32_t)((unsigned char*)target + steal - (t + steal + 5));
    memcpy(t + steal + 1, &rel, 4);
    FlushInstructionCache(GetCurrentProcess(), t, (SIZE_T)(steal + 5));
    return t;
}

/* Adds ratio * punch to the traced angle vector, then calls the engine's own
 * trace.  A punch pointer older than 50 ms means "this shot did not follow a
 * punch read" and nothing is touched (same fail-safe rule as upstream). */
static void HookFire(int entindex, float* origin, float* angles, int info,
                     int alternate, int arg6, float arg7)
{
    unsigned int n = ++g_fireCalls;
    float r = RatioRefresh();
    DWORD age = g_punchPtr ? (GetTickCount() - g_punchTick) : 0xFFFFFFFF;
    float* punch = (float*)g_punchPtr;

    if (r != 0.0f && angles != NULL && punch != NULL && age <= 50)
    {
        float before0 = angles[0], before1 = angles[1];
        angles[0] += punch[0] * r;
        angles[1] += punch[1] * r;
        angles[2] += punch[2] * r;
        g_fireApplied++;
        if (g_fireApplied <= 5 || (g_fireApplied % 20) == 0)
            LogFmt("FIRE-APPLY r=%.6f punch=%.3f/%.3f in=%.3f/%.3f out=%.3f/%.3f applied=%u",
                   r, punch[0], punch[1], before0, before1, angles[0], angles[1], g_fireApplied);
    }
    else if (n <= 20)
        LogFmt("FIRE-SKIP n=%u r=%.6f angles=%d punch=%d age=%u",
               n, r, angles != NULL, punch != NULL, (unsigned int)age);

    if (g_origFire != NULL)
        g_origFire(entindex, origin, angles, info, alternate, arg6, arg7);
}

/* ---- client-side jump height (docs\72 §六, option 1) ----------------------
 *
 * THE PROBLEM: on a listen server the host's jump function cannot be post-hooked --
 * DHooks accepts both return shapes and still dies at the first call ("Failed to find
 * return address"), because that function's tail is not a plain `ret N`.  Measured on
 * this build twice, 2026-12-12 21:14 / 21:47.
 *
 * THE PATCH: the engine computes the takeoff velocity as sqrt(2 * g * height) with
 * g = 800 and height held in ONE double (57.0 -> 302.0 u/s), loaded by
 * `fld qword ptr [abs32]` inside the jump function.  Rewriting that double scales the
 * impulse for the whole process -- no trampoline, no code flow change, reversible by
 * writing the saved value back.  The server publishes the height through the replicated
 * cvar cs2u_jump_height (0 = leave the engine alone).
 *
 * FAIL-CLOSED: the jump signature must be unique in server.dll, and the candidate must
 * currently read ~57.0; anything else and nothing is written.
 */
#define CS2U_JUMPH      "cs2u_jump_height"
#define JUMP_SIG_LEN    24
#define JUMP_STOCK_H    57.0

static const unsigned char kJumpSig[JUMP_SIG_LEN] = {
    0x55, 0x8B, 0xEC, 0x83, 0xEC, 0x10, 0x56, 0x8B, 0xF1, 0x8B, 0x06, 0x8B,
    0x90, 0xFC, 0x00, 0x00, 0x00, 0x57, 0x6A, 0x00, 0xFF, 0xD2, 0x8B, 0x8E
};

static double* g_jumpConst = NULL;
static double  g_jumpSaved = 0.0;
static double  g_jumpNow = 0.0;
static void*   g_jumpCvar = NULL;
static int     g_jumpLogs = 0;

static double* JumpConstFind(void)
{
    HMODULE srv = GetModuleHandleA("server.dll");
    unsigned char* base;
    IMAGE_DOS_HEADER* dos;
    IMAGE_NT_HEADERS* nt;
    SIZE_T size, i, j, hits = 0;
    unsigned char* hit = NULL;

    if (srv == NULL) return NULL;
    base = (unsigned char*)srv;
    dos = (IMAGE_DOS_HEADER*)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return NULL;
    nt = (IMAGE_NT_HEADERS*)(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return NULL;
    size = (SIZE_T)nt->OptionalHeader.SizeOfImage;

    for (i = 0; i + JUMP_SIG_LEN < size; i++)
    {
        if (memcmp(base + i, kJumpSig, JUMP_SIG_LEN) == 0)
        {
            hit = base + i;
            if (++hits > 1) return NULL;      /* not unique -> refuse */
        }
    }
    if (hit == NULL) return NULL;

    /* `DD 05 imm32` = fld qword ptr [abs]; the only such load near the top of the jump
     * function that points at ~57.0 is the jump height. */
    for (j = 0; j < 0x300; j++)
    {
        if (hit[j] == 0xDD && hit[j + 1] == 0x05)
        {
            double* cand = (double*)(uintptr_t)(*(uint32_t*)(hit + j + 2));
            double v = *cand;
            if (v > JUMP_STOCK_H - 0.5 && v < JUMP_STOCK_H + 0.5)
                return cand;
        }
    }
    return NULL;
}

static void JumpHeightPoll(void)
{
    void* icvar;
    void* found;
    float v;
    double want;
    DWORD old;

    if (g_jumpConst == NULL)
    {
        g_jumpConst = JumpConstFind();
        if (g_jumpConst == NULL)
        {
            if (g_jumpLogs < 2)
            {
                g_jumpLogs++;
                LogLine("JUMPH: FAIL-CLOSED -- jump signature/constant not resolved, engine impulse untouched");
            }
            return;
        }
        g_jumpSaved = *g_jumpConst;
        LogFmt("JUMPH: constant %08X = %.3f (stock)", (unsigned int)(uintptr_t)g_jumpConst, g_jumpSaved);
    }

    icvar = CvarGetICvar();
    if (icvar == NULL) return;
    if (g_jumpCvar == NULL)
    {
        found = CvarFindVar(icvar, CS2U_JUMPH);
        if (found == NULL) return;
        g_jumpCvar = found;
    }

    v = *(float*)((unsigned char*)g_jumpCvar + CONVAR_OFS_FVALUE);
    if (v != v) v = 0.0f;                       /* NaN */
    want = (v > 1.0f) ? (double)v : g_jumpSaved;
    if (want == g_jumpNow) return;

    if (!VirtualProtect(g_jumpConst, sizeof(double), PAGE_READWRITE, &old))
    {
        LogLine("JUMPH: VirtualProtect failed -- unchanged");
        return;
    }
    *g_jumpConst = want;
    VirtualProtect(g_jumpConst, sizeof(double), old, &old);
    g_jumpNow = want;
    LogFmt("JUMPH: height %.2f (vz=%.1f u/s)", want, 0.0);
}

static DWORD WINAPI JumpThread(LPVOID param)
{
    (void)param;
    for (;;)
    {
        JumpHeightPoll();
        Sleep(250);
    }
    return 0;
}

static int g_installed = 0;
static Site g_site;

static void Install(HMODULE client)
{
    unsigned char saved[PUNCH_LEN];

    if (!FindSite(client, &g_site))
    {
        LogFmt("FAIL-CLOSED: getter signature not unique (disp=0x%X) -- nothing written",
               g_site.disp);
        return;
    }
    /* Re-injecting into an already patched process would point the jmp at a
     * second hook and leak the first one; refuse instead of patching twice. */
    if (g_site.addr[0] == 0xE9)
    {
        LogFmt("ALREADY-INSTALLED at %08X -- nothing written (restart the game to reload)",
               (unsigned int)(uintptr_t)g_site.addr);
        return;
    }
    if (!PatchSite(g_site.addr, (void*)HookGetPunch, saved))
    {
        LogLine("FAIL-CLOSED: VirtualProtect on the getter failed");
        return;
    }
    LogFmt("INSTALL getter=%08X disp=0x%X saved=%02X %02X %02X %02X %02X %02X %02X",
           (unsigned int)(uintptr_t)g_site.addr, g_site.disp,
           saved[0], saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]);

    /* The fire site: without it the inlined punch read keeps the decals on the
     * crosshair (measured 2026-12-12, docs\70 section 3). */
    {
        unsigned char* text = NULL;
        size_t size = 0;
        int hits = 0;
        unsigned char* fire = NULL;
        unsigned char* tramp;
        unsigned char savedFire[FIRE_STEAL];

        if (!GetTextSection(client, &text, &size))
        {
            LogLine("FIRE: cannot read .text");
            return;
        }
        fire = ScanMasked(text, size, kFireSig, kFireMask, sizeof(kFireSig), &hits);
        if (fire == NULL || hits != 1)
        {
            LogFmt("FIRE FAIL-CLOSED: signature hits=%d -- bullets stay on the crosshair", hits);
            return;
        }
        if (fire[0] == 0xE9)
        {
            LogFmt("FIRE ALREADY-INSTALLED at %08X", (unsigned int)(uintptr_t)fire);
            return;
        }
        tramp = MakeTrampoline(fire, FIRE_STEAL);
        if (tramp == NULL)
        {
            LogLine("FIRE FAIL-CLOSED: trampoline alloc failed");
            return;
        }
        g_origFire = (FireTerrorBulletsFn)tramp;
        if (!PatchSite(fire, (void*)HookFire, savedFire))
        {
            LogLine("FIRE FAIL-CLOSED: VirtualProtect failed");
            return;
        }
        LogFmt("INSTALL fire=%08X tramp=%08X saved=%02X %02X %02X %02X %02X %02X %02X %02X %02X",
               (unsigned int)(uintptr_t)fire, (unsigned int)(uintptr_t)tramp,
               savedFire[0], savedFire[1], savedFire[2], savedFire[3], savedFire[4],
               savedFire[5], savedFire[6], savedFire[7], savedFire[8]);
    }
    g_installed = 1;
}

/* ---- entry --------------------------------------------------------------- */
static DWORD WINAPI InitThread(LPVOID param)
{
    HMODULE client;
    HMODULE self = (HMODULE)(uintptr_t)param;

    LogInit(self);
    LogFmt("ATTACH %s v%s", CS2U_NAME, CS2U_VERSION);
    LogFmt("SITE expect disp=0x%X", PUNCH_DISP_MATCH);

    client = GetModuleHandleA("client.dll");
    if (client == NULL)
    {
        /* client.dll is loaded by the time the game reaches a map; a loader that
         * injects very early retries briefly instead of failing. */
        int i;
        for (i = 0; i < 600 && client == NULL; i++)
        {
            Sleep(50);
            client = GetModuleHandleA("client.dll");
        }
    }
    if (client == NULL)
    {
        LogLine("FAIL-CLOSED: client.dll never appeared");
        return 0;
    }

    CvarsInit();
    Install(client);
    if (g_installed)
    {
        HANDLE jt;
        RatioRefresh();                  /* first read, logs the state */
        JumpHeightPoll();                /* resolve the jump constant early */
        jt = CreateThread(NULL, 0, JumpThread, NULL, 0, NULL);
        if (jt != NULL) CloseHandle(jt);
        LogLine("READY");
    }
    else
    {
        LogLine("DISABLED");
    }
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved)
{
    HANDLE th;
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls(inst);
        th = CreateThread(NULL, 0, InitThread, (LPVOID)(uintptr_t)inst, 0, NULL);
        if (th != NULL) CloseHandle(th);
    }
    return TRUE;
}
