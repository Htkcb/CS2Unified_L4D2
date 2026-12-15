/* GENERATED FILE -- do not edit.
 * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1
 * Purpose: the optional marks that let the management layer load before any package exists
 * Included by: cs2unified.sp
 *
 * docs\54 stage 3: the declaration, the optional mark and the CreateNative call
 * were three hand-written copies of the same 32 names. Verify fails when this
 * file disagrees with the table (tools\verify.ps1, generated-contract gate). */

#if !defined _cs2u_link_marks_included
#define _cs2u_link_marks_included

void CS2U_LinkMarkOptionals()
{
    /* cs2movement */
    MarkNativeAsOptional("CS2M_CheckParamsReady");
    MarkNativeAsOptional("CS2M_Cmd_SelfTest");
    MarkNativeAsOptional("CS2M_MoveApplyGlobal");
    MarkNativeAsOptional("CS2M_MoveCheckSlideReadiness");
    MarkNativeAsOptional("CS2M_MoveLicenceEnabled");
    MarkNativeAsOptional("CS2M_MoveReassertGlobal");
    MarkNativeAsOptional("CS2M_MoveSetSpeedLicence");
    MarkNativeAsOptional("CS2M_MoveSkipNotSurvivor");
    MarkNativeAsOptional("CS2M_PrintStatus");
    MarkNativeAsOptional("CS2M_SetWeaponSpeed");
    MarkNativeAsOptional("CS2M_WeaponSpeedLookup");
    MarkNativeAsOptional("CS2M_OnPlayerRunCmd");
    MarkNativeAsOptional("CS16_ModelAvailable");
    MarkNativeAsOptional("CS16_ModelName");
    MarkNativeAsOptional("CS16_ModelOf");
    MarkNativeAsOptional("CS16_ModelSwitch");
    MarkNativeAsOptional("CS16_OnRunCmd");
    MarkNativeAsOptional("CS16_PrintStatus");
    MarkNativeAsOptional("CS16_ReloadWeaponTable");
    MarkNativeAsOptional("CS16_ShouldTakeOver");
    MarkNativeAsOptional("CS16_StateOf");

    /* cs2feel */
    MarkNativeAsOptional("CS2F_IsActive");
    MarkNativeAsOptional("CS2F_SignaturesValid");
    MarkNativeAsOptional("CS2F_GetWeaponCount");
    MarkNativeAsOptional("CS2F_GetMappedCount");
    MarkNativeAsOptional("CS2F_GetNativeCount");
    MarkNativeAsOptional("CS2F_VerifySignatures");
    MarkNativeAsOptional("CS2F_GetSigOffset");
    MarkNativeAsOptional("CS2F_GetSigError");
    MarkNativeAsOptional("CS2F_GetSpreadProfile");
    MarkNativeAsOptional("CS2F_GetResolvedProfile");
    MarkNativeAsOptional("CS2F_PrintStatus");
    MarkNativeAsOptional("CS2F_OnPlayerRunCmd");
}

#endif
