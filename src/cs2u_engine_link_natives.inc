/* GENERATED FILE -- do not edit.
 * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1
 * Purpose: the native declarations of the cs2movement package
 * Included by: cs2u_engine_link.sp
 *
 * docs\54 stage 3: the declaration, the optional mark and the CreateNative call
 * were three hand-written copies of the same 32 names. Verify fails when this
 * file disagrees with the table (tools\verify.ps1, generated-contract gate). */

#if !defined _cs2u_engine_link_natives_included
#define _cs2u_engine_link_natives_included

/* cs2movement: the members the management layer calls. Names match
 * cs2movement.sp's CreateNative calls exactly -- both halves are
 * rendered from the same table row, so a rename cannot reach one without the other. */
native bool CS2M_CheckParamsReady();
native int CS2M_Cmd_SelfTest(int client, int args);
native bool CS2M_MoveApplyGlobal();
native void CS2M_MoveCheckSlideReadiness(const char[] where);
native bool CS2M_MoveLicenceEnabled();
native void CS2M_MoveReassertGlobal();
native void CS2M_MoveSetSpeedLicence(int client, float speed, float duckSpeed);
native int CS2M_MoveSkipNotSurvivor();
native void CS2M_PrintStatus(int client);
native void CS2M_SetWeaponSpeed(const char[] cls, float speed);
native bool CS2M_WeaponSpeedLookup(const char[] cls, float &speed);
native Action CS2M_OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3],
                                  float angles[3], int &weapon, int &subtype, int &cmdnum,
                                  int &tickcount, int &seed, int mouse[2]);
native bool CS16_ModelAvailable();
native void CS16_ModelName(int model, char[] buf, int maxlen);
native int CS16_ModelOf(int client);
native bool CS16_ModelSwitch(int client, int want, bool persist);
native Action CS16_OnRunCmd(int client, int &buttons, float vel[3], float angles[3]);
native void CS16_PrintStatus(int client);
native bool CS16_ReloadWeaponTable();
native bool CS16_ShouldTakeOver(int client);
native int CS16_StateOf(int client);

#endif
