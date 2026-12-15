/**
 * cs2u_feel_link.sp -- the ONE channel through which the management layer
 * touches the feel package (docs\54 stage D step 4).
 *
 * WHY THIS FILE EXISTS
 * --------------------
 * Up to 1.0.42 the management layer compiled src\feel\* and every CS2F_ call was
 * a local function call that could not fail.  After stage D those calls cross a
 * plugin boundary, and the point of the split is that the boundary can be
 * BROKEN -- cs2feel.smx may refuse to load (wrong engine), never be installed, or
 * be built from another tree.  This plugin must stay up and say so (docs\54 §5
 * rows 2, 4, 7).
 *
 * Same shape as cs2u_engine_link.sp, on purpose: guard first, forward second,
 * nothing else.  verify's gates take the link files as a set, so both files are
 * held to the same three rules (guard, one native per wrapper, all declarations
 * marked optional).
 *
 * WHY THERE IS NO REPLY HELPER HERE
 * ---------------------------------
 * The movement link has one, because it must print a sentence the management
 * layer owns.  Feel's only printable path is the status block, so the wrapper
 * returns "did I print" and the caller (cs2u_core.sp, which owns CS2U_Reply)
 * writes the sentence.  That keeps the three reply copies at three -- verify
 * pins them as textually identical, and a fourth copy would have to be kept in
 * sync by hand.
 */

#if defined _cs2u_feel_link_included
 #endinput
#endif
#define _cs2u_feel_link_included

/* The feel package's published surface -- the members the management layer
 * calls. Seven of them are the module's own older natives (they were exported
 * when cs2feel was a standalone plugin); the rest are stage D additions. Names
 * match cs2feel.sp's CreateNative calls exactly, because both sides are RENDERED
 * from tools\link_contract.json by tools\gen_engine_link.ps1 -- see the note in
 * cs2u_engine_link.sp and docs\54 stage 3. */
#include "cs2u_feel_link_natives.inc"

/* Two questions, both required (docs\54 D5): LibraryExists("cs2feel") answers
 * "a package is loaded", LibraryExists(CS2_CONTRACT_FEEL) answers "it publishes
 * the surface this file declares".  The second one exists because the first
 * cannot tell an older build from this one, and a call to a name an older build
 * does not publish raises "Native is not bound" at CALL time -- which
 * MarkNativeAsOptional cannot prevent. */
bool g_bFeelLink = false;
bool g_bFeelLinkSkewLogged = false;

void CS2UFeelLinkRefresh()
{
    bool loaded  = LibraryExists("cs2feel");
    bool current = LibraryExists(CS2_CONTRACT_FEEL);

    g_bFeelLink = loaded && current;

    if (loaded && !current)
    {
        if (!g_bFeelLinkSkewLogged)
        {
            g_bFeelLinkSkewLogged = true;
            LogError("FEEL-LINK-PARTIAL package loaded but contract tag %s is missing -- cs2feel.smx and cs2unified.smx were not built from the same tree; the feel layer reports dead until they are",
                     CS2_CONTRACT_FEEL);
        }
    }
    else
    {
        g_bFeelLinkSkewLogged = false;
    }
}

/* ---- wrappers -------------------------------------------------------------
 * Fallbacks are the layer's own "nothing" vocabulary: false, 0, -1 (an offset
 * that cannot be one), an empty error string, and a status block that says
 * "did not print" so the caller can write its own sentence.
 * -------------------------------------------------------------------------- */

bool CS2FE_IsActive()
{
    if (!g_bFeelLink) return false;
    return CS2F_IsActive();
}

bool CS2FE_SignaturesValid()
{
    if (!g_bFeelLink) return false;
    return CS2F_SignaturesValid();
}

bool CS2FE_VerifySignatures()
{
    if (!g_bFeelLink) return false;
    return CS2F_VerifySignatures();
}

int CS2FE_WeaponCount()
{
    if (!g_bFeelLink) return 0;
    return CS2F_GetWeaponCount();
}

int CS2FE_MappedCount()
{
    if (!g_bFeelLink) return 0;
    return CS2F_GetMappedCount();
}

int CS2FE_NativeCount()
{
    if (!g_bFeelLink) return 0;
    return CS2F_GetNativeCount();
}

int CS2FE_SigOffset()
{
    if (!g_bFeelLink) return -1;
    return CS2F_GetSigOffset();
}

void CS2FE_SigError(char[] buf, int maxlen)
{
    if (!g_bFeelLink)
    {
        strcopy(buf, maxlen, "");
        return;
    }
    CS2F_GetSigError(buf, maxlen);
}

int CS2FE_SpreadProfile()
{
    if (!g_bFeelLink) return 0;
    return CS2F_GetSpreadProfile();
}

/* 0 is CS2F_PROFILE_NONE: "no profile resolved", which is also the honest answer
 * when the package is absent (nothing is being compensated). */
int CS2FE_ResolvedProfile(float tickrate, int requested)
{
    if (!g_bFeelLink) return 0;
    return CS2F_GetResolvedProfile(tickrate, requested);
}

/* Returns "did I print": the caller (cs2u_core.sp, which owns CS2U_Reply) writes
 * the package-absent sentence.  That is why this link has no reply helper of its
 * own -- see the file header. */
bool CS2FE_PrintStatus(int client)
{
    if (!g_bFeelLink) return false;
    CS2F_PrintStatus(client);
    return true;
}

/* No CS2FE_ResetClient: the per-client feel state is reset by the package's own
 * OnClientDisconnect (cs2feel.sp).  A second caller would reset the slot twice,
 * and the layer that owns the state owns its reset. */

/* Dispatch.  Plugin_Continue on fallback: without the package there is no feel
 * layer to run, and the caller's merge logic treats Continue exactly like
 * "nothing changed" -- same rule as the movement dispatch. */
Action CS2FE_OnPlayerRunCmd(int client, int &buttons, int &impulse,
                            float vel[3], float angles[3], int &weapon,
                            int &subtype, int &cmdnum, int &tickcount,
                            int &seed, int mouse[2])
{
    if (!g_bFeelLink) return Plugin_Continue;
    return CS2F_OnPlayerRunCmd(client, buttons, impulse, vel, angles,
                               weapon, subtype, cmdnum, tickcount,
                               seed, mouse);
}
