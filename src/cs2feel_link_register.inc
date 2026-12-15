/* GENERATED FILE -- do not edit.
 * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1
 * Purpose: the CreateNative calls that publish the cs2feel surface
 * Included by: cs2feel.sp
 *
 * docs\54 stage 3: the declaration, the optional mark and the CreateNative call
 * were three hand-written copies of the same 32 names. Verify fails when this
 * file disagrees with the table (tools\verify.ps1, generated-contract gate). */

#if !defined _cs2feel_link_register_included
#define _cs2feel_link_register_included

void CS2F_RegisterLinkNatives()
{
    CreateNative("CS2F_GetNativeCount", Native_CS2F_GetNativeCount);
    CreateNative("CS2F_VerifySignatures", Native_CS2F_VerifySignatures);
    CreateNative("CS2F_GetSigOffset", Native_CS2F_GetSigOffset);
    CreateNative("CS2F_GetSigError", Native_CS2F_GetSigError);
    CreateNative("CS2F_GetSpreadProfile", Native_CS2F_GetSpreadProfile);
    CreateNative("CS2F_GetResolvedProfile", Native_CS2F_GetResolvedProfile);
    CreateNative("CS2F_PrintStatus", Native_CS2F_PrintStatus);
    CreateNative("CS2F_OnPlayerRunCmd", Native_CS2F_OnPlayerRunCmd);

    /* Not rendered here on purpose -- the upstream module publishes these:
     *   CS2F_IsActive
     *   CS2F_SignaturesValid
     *   CS2F_GetWeaponCount
     *   CS2F_GetMappedCount
     * They stay in the contract so the three-way set is complete; a second
     * CreateNative for the same name would fail at load time. */
}

#endif
