/* GENERATED FILE -- do not edit.
 * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1
 * Purpose: the CreateNative calls that publish the cs2movement surface
 * Included by: cs2movement.sp
 *
 * docs\54 stage 3: the declaration, the optional mark and the CreateNative call
 * were three hand-written copies of the same 32 names. Verify fails when this
 * file disagrees with the table (tools\verify.ps1, generated-contract gate). */

#if !defined _cs2movement_link_register_included
#define _cs2movement_link_register_included

void CS2M_RegisterLinkNatives()
{
    CreateNative("CS2M_CheckParamsReady", Native_CS2M_CheckParamsReady);
    CreateNative("CS2M_Cmd_SelfTest", Native_CS2M_Cmd_SelfTest);
    CreateNative("CS2M_MoveApplyGlobal", Native_CS2M_MoveApplyGlobal);
    CreateNative("CS2M_MoveCheckSlideReadiness", Native_CS2M_MoveCheckSlideReadiness);
    CreateNative("CS2M_MoveLicenceEnabled", Native_CS2M_MoveLicenceEnabled);
    CreateNative("CS2M_MoveReassertGlobal", Native_CS2M_MoveReassertGlobal);
    CreateNative("CS2M_MoveSetSpeedLicence", Native_CS2M_MoveSetSpeedLicence);
    CreateNative("CS2M_MoveSkipNotSurvivor", Native_CS2M_MoveSkipNotSurvivor);
    CreateNative("CS2M_PrintStatus", Native_CS2M_PrintStatus);
    CreateNative("CS2M_SetWeaponSpeed", Native_CS2M_SetWeaponSpeed);
    CreateNative("CS2M_WeaponSpeedLookup", Native_CS2M_WeaponSpeedLookup);
    CreateNative("CS2M_OnPlayerRunCmd", Native_CS2M_OnPlayerRunCmd);
    CreateNative("CS16_ModelAvailable", Native_CS16_ModelAvailable);
    CreateNative("CS16_ModelName", Native_CS16_ModelName);
    CreateNative("CS16_ModelOf", Native_CS16_ModelOf);
    CreateNative("CS16_ModelSwitch", Native_CS16_ModelSwitch);
    CreateNative("CS16_OnRunCmd", Native_CS16_OnRunCmd);
    CreateNative("CS16_PrintStatus", Native_CS16_PrintStatus);
    CreateNative("CS16_ReloadWeaponTable", Native_CS16_ReloadWeaponTable);
    CreateNative("CS16_ShouldTakeOver", Native_CS16_ShouldTakeOver);
    CreateNative("CS16_StateOf", Native_CS16_StateOf);
}

#endif
