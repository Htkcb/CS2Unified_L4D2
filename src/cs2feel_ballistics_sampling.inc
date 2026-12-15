/**
 * cs2feel_ballistics_sampling.inc -- public read-only surface of the CS2
 * ballistics sampler (schema cs2feel.ballistics.v1).
 *
 * The sampler stores only values that have a shipped-data source.  It does not
 * write entities and does not change the recoil/spread/ballistics runtime
 * paths.  The existing per-shot punch table (configs/cs2feel/punch_sequences.cfg)
 * remains the source of measured recoil; this surface exposes the per-weapon
 * accuracy, cadence and recovery fields that sit beside it.
 */
#if defined _cs2feel_ballistics_sampling_included
 #endinput
#endif
#define _cs2feel_ballistics_sampling_included

#define CS2F_SAMPLE_CFG "configs/cs2feel/ballistics_sampling.cfg"

enum CS2F_BallisticsProfileField
{
    CS2F_BallisticsProfile_CycleTime = 0,
    CS2F_BallisticsProfile_Rpm,
    CS2F_BallisticsProfile_Spread,
    CS2F_BallisticsProfile_InaccuracyStand,
    CS2F_BallisticsProfile_InaccuracyCrouch,
    CS2F_BallisticsProfile_InaccuracyMove,
    CS2F_BallisticsProfile_InaccuracyFire,
    CS2F_BallisticsProfile_InaccuracyJump,
    CS2F_BallisticsProfile_InaccuracyJumpInitial,
    CS2F_BallisticsProfile_InaccuracyJumpApex,
    CS2F_BallisticsProfile_InaccuracyLand,
    CS2F_BallisticsProfile_RecoveryTimeStand,
    CS2F_BallisticsProfile_RecoveryTimeCrouch,
    CS2F_BallisticsProfile_RecoveryTimeStandFinal,
    CS2F_BallisticsProfile_RecoveryTimeCrouchFinal,
    CS2F_BallisticsProfile_RecoilMagnitude,
    CS2F_BallisticsProfile_RecoilMagnitudeVariance,
    CS2F_BallisticsProfile_RecoilAngle,
    CS2F_BallisticsProfile_RecoilAngleVariance,
    CS2F_BallisticsProfile_RecoilSeed,
    CS2F_BallisticsProfile_PunchCount,
    CS2F_BallisticsProfile_PunchCycle,
    CS2F_BallisticsProfile_Count
};

enum CS2F_BallisticsSampleField
{
    CS2F_BallisticsSample_Pitch = 0,
    CS2F_BallisticsSample_Yaw,
    CS2F_BallisticsSample_VelPitch,
    CS2F_BallisticsSample_VelYaw,
    CS2F_BallisticsSample_FireInterval,
    CS2F_BallisticsSample_Rpm,
    CS2F_BallisticsSample_Spread,
    CS2F_BallisticsSample_InaccuracyStand,
    CS2F_BallisticsSample_InaccuracyCrouch,
    CS2F_BallisticsSample_InaccuracyMove,
    CS2F_BallisticsSample_InaccuracyFire,
    CS2F_BallisticsSample_InaccuracyJump,
    CS2F_BallisticsSample_RecoveryTimeStand,
    CS2F_BallisticsSample_RecoveryTimeCrouch,
    CS2F_BallisticsSample_PunchRow,
    CS2F_BallisticsSample_PunchRows,
    CS2F_BallisticsSample_PunchCycle,
    CS2F_BallisticsSample_Count
};

enum CS2F_BallisticsCondition
{
    CS2F_BallisticsCondition_Stand = 0,
    CS2F_BallisticsCondition_Crouch,
    CS2F_BallisticsCondition_Move,
    CS2F_BallisticsCondition_Jump,
    CS2F_BallisticsCondition_JumpInitial,
    CS2F_BallisticsCondition_JumpApex,
    CS2F_BallisticsCondition_Land,
    CS2F_BallisticsCondition_Count
};

/**
 * Number of profiles loaded from cs2feel.ballistics.v1 (0 when the file is
 * missing/invalid; the active table is never replaced by a failed reload).
 */
native int CS2F_GetBallisticsProfileCount();

/**
 * Copy one profile.  weaponId is the 1-based id from CS2F_GetWeaponId.
 * Returns 1 on success, 0 when the id has no loaded profile.
 */
native int CS2F_GetBallisticsProfile(int weaponId, float out[CS2F_BallisticsProfileField]);

/**
 * Sample one shot (1-based) from the measured punch table plus the profile.
 * wrap=1 folds rows past the measured steady cycle exactly like MOD-3.
 * Returns 1 on success, 0 when the weapon has no sequence/profile or the row
 * is outside the table with wrap disabled.
 */
native int CS2F_GetBallisticsSample(int weaponId, int shot, bool wrap,
                                    float out[CS2F_BallisticsSampleField]);

/**
 * Read one posture/condition inaccuracy (CS2 penalty units).  For Stand and
 * Crouch, recovery also receives the matching CS2 recovery_time_* (seconds);
 * other conditions receive 0.0 in recovery.  Returns 1 when supported.
 */
native int CS2F_GetBallisticsCondition(int weaponId, CS2F_BallisticsCondition condition,
                                       float &inaccuracy, float &recovery);
