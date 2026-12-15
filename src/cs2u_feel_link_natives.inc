/* GENERATED FILE -- do not edit.
 * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1
 * Purpose: the native declarations of the cs2feel package
 * Included by: cs2u_feel_link.sp
 *
 * docs\54 stage 3: the declaration, the optional mark and the CreateNative call
 * were three hand-written copies of the same 32 names. Verify fails when this
 * file disagrees with the table (tools\verify.ps1, generated-contract gate). */

#if !defined _cs2u_feel_link_natives_included
#define _cs2u_feel_link_natives_included

/* cs2feel: the members the management layer calls. Names match
 * cs2feel.sp's CreateNative calls exactly -- both halves are
 * rendered from the same table row, so a rename cannot reach one without the other. */
native bool CS2F_IsActive();
native bool CS2F_SignaturesValid();
native int CS2F_GetWeaponCount();
native int CS2F_GetMappedCount();
native int CS2F_GetNativeCount();
native bool CS2F_VerifySignatures();
native int CS2F_GetSigOffset();
native void CS2F_GetSigError(char[] buf, int maxlen);
native int CS2F_GetSpreadProfile();
native int CS2F_GetResolvedProfile(float tickrate, int requested);
native void CS2F_PrintStatus(int client);
native Action CS2F_OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3],
                                  float angles[3], int &weapon, int &subtype, int &cmdnum,
                                  int &tickcount, int &seed, int mouse[2]);

#endif
