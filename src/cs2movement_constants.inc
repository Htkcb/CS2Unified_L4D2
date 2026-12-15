/**
 * cs2movement_constants.inc -- compile-time constants shared by BOTH entries.
 *
 * WHY THIS FILE EXISTS (docs\53 section 7.13, the Stage C prerequisite)
 * --------------------------------------------------------------------
 * After the split, the management layer no longer compiles the movement and
 * cs1.6 sources, but it still needs to SPEAK their vocabulary: the menu cycles
 * the model enum, the layer table compares CS16_StateOf against FAILSAFE and
 * prints the movement version in its LOAD line. Enums and #defines do not
 * cross a plugin boundary at runtime -- they have to be compile-time text in
 * both compilation units, from ONE source so they cannot drift.
 *
 * WHAT BELONGS HERE
 *   Values the management layer reads or writes by name. Engine-only macros
 *   (CS2M_PREFIX, CS16_MODEL_NAME_LEN, CS16_JUMP_VIA_RUNCMD, the paths) stay
 *   in their engine files: a constant only one side uses is not a contract.
 *
 * Runtime values (per-client model, state, counters) do NOT live here -- they
 * cross the boundary as natives (src\cs2u_engine_link.sp), never as shared
 * memory.
 */

#if defined _cs2movement_constants_included
 #endinput
#endif
#define _cs2movement_constants_included

/* The movement engine's version. Both smx compile from the same tree, so one
 * define keeps the LOAD line and the package's myinfo in agreement -- the same
 * rule that moved the unified entry's myinfo behind its includes (one version
 * number in the tree, not two). */
#define CS2M_VERSION "0.5.9"

/* The feel engine's version, moved here by patches\feel_constants\apply.ps1
 * (docs\54 stage D step 1).  Same rule as CS2M_VERSION: the management layer's
 * LOAD line prints it, and after the third split it stops compiling the feel
 * sources -- one macro in a shared include is the only channel that cannot
 * drift.  The file name still says "movement" because it predates this; the
 * header's job is "cross-package contract text", not "movement". */
#define CS2F_VERSION "0.5.7-m11"

/* The feel package's contract tag (stage D step 3): registered by cs2feel.smx
 * next to its library name, required by cs2u_feel_link.sp once that link
 * exists.  Same shape and same reason as CS2_CONTRACT_MOVEMENT. */
#define CS2_CONTRACT_FEEL "cs2feel.api1"

/* ---- the cross-package CONTRACT TAG (docs\54 D5) ---------------------------
 *
 * `LibraryExists("cs2movement")` answers "the package is loaded".  It does NOT
 * answer "the package publishes the surface cs2u_engine_link.sp was written
 * against": an older build registers the same library while its native list is
 * shorter, and every call to a name it does not publish raises "Native is not
 * bound" AT CALL TIME -- MarkNativeAsOptional prevents the load failure, not
 * the call failure.  Version skew therefore has to be expressible.
 *
 * The tag is the expression: the package registers it next to the library name,
 * the link requires both.  One macro, both compilation units, so a surface
 * change moves the two sides together -- there is nothing to remember.
 *
 * Bump the suffix when the published native list changes (adding OR removing).
 * Stage D gives the feel package its own tag: CS2_CONTRACT_FEEL.
 *
 * THE PREFIX IS PART OF THE CONTRACT.  A cross-package value is named CS2_*,
 * never CS2U_*: verify's "the movement package names no management symbol"
 * gate treats CS2U_<letter> as a management dependency (that is what makes the
 * package buildable on its own), and it caught this macro's first name
 * (CS2U_CONTRACT_MOVEMENT) within one run.  Owner-specific values keep their
 * owner prefix below (CS2M_ / CS16_); only what BOTH sides speak is CS2_. */
#define CS2_CONTRACT_MOVEMENT "cs2movement.api1"

/* P2: the per-tick physics is live.  Keep the macro so the refuse path in
 * sm_cs2u_model stays explicit rather than being deleted. */
#define CS16_PHYSICS_READY   1

/* Model selection (ADR-2).  BASELINE is "not chosen": the client follows the
 * engine exactly as 1.0.19 did, which is what makes the feature opt-in. */
enum
{
    CS16_MODEL_BASELINE = 0,
    CS16_MODEL_CS2      = 1,
    CS16_MODEL_CS16     = 2
};

/* Switch state machine (ADR-3).  FAILSAFE is terminal for the client until the
 * next successful switch: the layer stops writing and the player is back on
 * native movement. */
enum
{
    CS16_STATE_IDLE = 0,
    CS16_STATE_REVOKING,
    CS16_STATE_VERIFYING,
    CS16_STATE_APPLYING,
    CS16_STATE_FAILSAFE
};

/* ---- the cross-package helpers (docs\54 D12 / D13) ------------------------
 *
 * THE PREFIX lives here now.  It used to be defined in BOTH entries ("same text
 * as the unified layer's prefix ... repeated below rather than imported"), which
 * is a silent-divergence trap: change one and the log stops being searchable.
 * Both compilation units include this file, so this is the one place it can be
 * written once.  verify's "the movement package names no management symbol"
 * gate allow-lists CS2U_PREFIX by name, so a macro is the only shape that may
 * cross. */
#define CS2U_PREFIX "[CS2Unified]"

/* THE EMPTY-VALUE SEMANTICS live here too: a missing ConVar reads as zero/false
 * rather than as a crash, because the status command has to survive a server
 * whose config never loaded -- that is exactly when someone runs it.  Three
 * flavours of this (management, the movement status block, the layer table)
 * each had their own copy; the layer table had a fourth, smaller one.
 *
 * `stock` so an entry that never calls one does not warn about it. */
stock int CS2_CvInt(const char[] name)
{
    ConVar cv = FindConVar(name);
    return cv == null ? 0 : GetConVarInt(cv);
}

stock float CS2_CvFloat(const char[] name)
{
    ConVar cv = FindConVar(name);
    return cv == null ? 0.0 : GetConVarFloat(cv);
}

stock bool CS2_CvBool(const char[] name)
{
    ConVar cv = FindConVar(name);
    return cv != null && GetConVarBool(cv);
}

/* WHY THE REPLY HELPER IS *NOT* HERE: SourcePawn cannot forward a variadic
 * `any ...` to another variadic function, so one implementation would force
 * every existing call site onto a new name.  There are three copies of four
 * lines instead (CS2U_Reply / CS2M_StatusReply / CS2UEngineLinkReply), and
 * verify pins their bodies as textually identical -- "one behaviour, three
 * copies, proven equal" rather than a promise to remember all three. */
