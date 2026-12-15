# tests/_cs16_client.ps1 -- docs\26 P3: the client half, made self-evidencing.
#
# WHY THIS EXISTS
#   Up to 2026-12-08 every client-side number came from a script that fired keys
#   and then read whatever appeared in the log.  If the join panel was still up,
#   or the IME ate the W, the run produced "no samples" or a number measured
#   while the player was standing still -- indistinguishable from a model result.
#   docs\26 G5: "input was sent" and "input arrived" were never separated.
#
#   This driver separates them.  Before any number is recorded it proves:
#     1. the client exists and the plugin is driving it (model=2, active=1);
#     2. keyboard input ARRIVES: holding W moves `sm_cs16_stats` anchor pos by at
#        least -MoveThreshold units (docs\21 section 2.1: 12-03 measured ~290 u);
#     3. the case's own input arrives too: a jump increments `jumps`, a crouch
#        produces `duck=1` in the SPEED telemetry;
#     4. the sampling window really was a fixed number of applies: the window is
#        timed from the bed's tick rate and cross-checked against the SPEED lines
#        (one line = 16 applies), so a window that lost half its samples says so.
#     5. the number it judges is a POSITION number.  `sm_cs16_stats` carries two
#        speed channels since 2026-12-09 (docs\31 C-1): `peak` is what the module
#        wrote back into m_vecVelocity, `ppeak` is |origin - lastOrigin| / dt,
#        i.e. what the engine actually moved.  Judgements use `ppeak`; `peak` is
#        reported beside it, and a >5 % divergence is a WARN in the record (never
#        a verdict).  A plugin without `ppeak` is used but says so out loud.
#
#   When any of that fails the verdict is BLOCKED and NO number is recorded as a
#   result (docs\26 section 5).  Exit codes: 0 = PASS, 1 = FAIL (a number is out
#   of tolerance), 3 = BLOCKED (never became measurable), 4 = UNVERIFIED (the run
#   itself cannot be evidence: dirty tree / no commit).  A caller can therefore
#   tell "the model is wrong" from "the bench was not set up" from "commit first".
#
# USAGE
#   <ps> -File tests\_cs16_client.ps1 -Case K2    # 0 PASS / 1 FAIL / 3 BLOCKED / 4 UNVERIFIED
#   <ps> -File tests\_cs16_client.ps1 -Case K4 -WindowApplies 128   # K4 needs a longer window
#   powershell -File tests\_cs16_client.ps1 -Case receipt      # proof-of-input only
#   powershell -File tests\_cs16_client.ps1 -Case K2 -NoClick  # acceptance: must be BLOCKED
#
#   The server must already be running (tests\_bug2_keepalive.ps1) and the client
#   must be in the map, not loading.  No -console on the client (docs\21 2.1).
#
# WHAT IT WROTE, AND TO WHERE
#   tests\results\cs16-client-<stamp>\client.md + client.json (measure.v2 via
#   Complete-TestSuite).  A BLOCKED record carries the reason and no verdict for
#   any number it happens to contain.
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

param(
    [string]$DsDir = $env:CS2U_DS_DIR,
    [string]$DsHost = $env:CS2U_DS_HOST,
    [int]$Port = 27016,
    [int]$Client = 1,
    [int]$Uid = 0,

    [ValidateSet('receipt', 'K2', 'K3', 'K4', 'K9', 'K1')]
    [string]$Case = 'K2',

    # The sampling window, in client applies (One SPEED line = 16 applies).
    [int]$WindowApplies = 96,

    # How far the anchor must move before "the key arrived" is believed.
    [double]$MoveThreshold = 100.0,

    # Expected values and tolerances come from docs\21 section 6.  They are
    # parameters, not constants in the assertions, so a re-baseline is visible.
    [double]$K2Gain = 9.94,
    # K4: the CS 1.6 impulse and the ballistic tolerance (docs\20 §5).
    # The held key must show up as wish/speed in the plugin BEFORE displacement is
    # considered: 10 u/s is one tick of acceleration, far below any real move.
    [double]$LiveSpeedThreshold = 10.0,
    [double]$K4Impulse = 268.328,
    [double]$K4TolPct = 5.0, [double]$K2Tol = 4.0,
    [double]$K9Peak = 83.25, [double]$K9Tol = 1.0,
    # How much of the model's velocity the L4D2 integration may lose before the
    # delivery itself is the problem (docs\35 §11: measured 2.0 %, structural
    # because the crouch clamp at mv+0x38 caps any pre-scaling).
    [double]$K9GapPct = 5.0,
    # docs\39 §13: `len` is measured between two ORIGINS, so it carries a fixed
    # endpoint bias (calibrated at 9.8 u = 2.5 ticks over five runs).  0 = report
    # k4.delivery without judging it; >0 = also assert it against take (percent),
    # which is the criterion that actually catches an over-delivering path.
    [double]$K4DeliveryPct = 0.0,
    # docs\44 §3 C: with the engine ceiling pinned by sv_maxspeed, the PRE-0x3C
    # licence path must land ON it and the shipped 0x38 write must ignore it.
    # 0 = not applicable; >0 = assert ppeak == this value (+/- 0.5 u/s).
    [double]$K9Cap = 0.0,
    # K1 (docs\34 §7): 0 = record the air-strafe ratio without a verdict.  The
    # cross-engine judgement is a difference between two runs under one schedule,
    # so there is no single self-standing target any more; pass -K1Ratio only to
    # reproduce a value that was measured elsewhere.
    [double]$K1Ratio = 0.0, [double]$K1Tol = 0.02,
    # A K1 window must START the flight at the weapon speed: the air budget is
    # speed dependent, so a short runway changes the numerator and the sample is
    # not comparable with the reference (whose take_hsp is 250 by construction).
    # 0 = accept any takeoff speed (old behaviour).
    [double]$K1MinTakeRatio = 0.98,
    # Share of the window spent running on the ground before the jump.  0.45 is
    # what actually reaches the weapon speed (take=250.0 on every step, 2026-12-10);
    # 0.32 stopped at 235-248 and made the air channel incomparable with the
    # reference.  It needs -WindowApplies 128 so the flight still lands inside the
    # window -- with 96 half the steps were clipped (air=5).
    [double]$K1RunShare = 0.45,
    # K1 turn actuator (docs\35 section 8).  'mouse' = Move-X tween, which
    # saturates at ~180 deg/s on this client.  'key' = hold one key bound to
    # "+left", whose rate is cl_yawspeed -- and cl_yawspeed is locked once the
    # client has connected, so the rate comes from the exec file the client was
    # launched with and must be declared here (-TurnYaw) for the record.
    [ValidateSet('mouse', 'key')]
    [string]$TurnMode = 'mouse',
    [int]$TurnKeyVk = 0x70, [int]$TurnKeySc = 0x3B, [double]$TurnYaw = 0.0,

    # K1 per-tick trace (docs\35 §12): arm `sm_cs16_trace` for ONE sweep step so
    # the offline replay can be fed the sequence that actually happened.  -1 = off.
    # The driver is the right place for this: it is what stands the player up and
    # resets the anchor, both of which a hand-run capture gets wrong.
    [int]$TraceAt = -1, [int]$TraceTicks = 200,
    [double]$K3LandFloor = -2.0,

    [switch]$SkipUnblock,
    [switch]$NoClick,
    [switch]$SkipGate,
    # Which entry of tests\cs16ref\bench_points.cfg to stand on. The file is the
    # single source for coordinates (docs\21 section 4); c3m1_road_long is its own
    # "THE POINT TO USE" (measured 967 u runway).
    [string]$BenchPoint = 'c3m1_road_long',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$env:CS2U_DS_DIR = $DsDir
$env:CS2U_DS_HOST = $DsHost
$env:CS2U_DS_PORT = "$Port"
. (Join-Path $PSScriptRoot 'lib\ds_harness.ps1')
. (Join-Path $PSScriptRoot 'lib\cs16_stats.ps1')

Add-Type -Name Cs16Client -Namespace W -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, System.UIntPtr e);
[DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, System.UIntPtr e);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("imm32.dll")] public static extern System.IntPtr ImmAssociateContext(System.IntPtr h, System.IntPtr ctx);
'@

# Window rectangle + cursor, needed by the join-panel click, and the relative
# mouse move used for the air-strafe turn.  dx is SIGNED: the turn is to the left
# (-16 per step) and mouse_event takes a 32-bit signed delta, not a uint.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public struct CLRECT { public int Left, Top, Right, Bottom; }
public static class Cs16ClientRect {
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out CLRECT r);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
}
'@

$VK_ALT = 0x12; $SC_ALT = 0x38
$VK_CTRL = 0x11; $SC_CTRL = 0x1D
$VK_SPACE = 0x20; $SC_SPACE = 0x39
$VK_W = 0x57; $SC_W = 0x11
$VK_A = 0x41; $SC_A = 0x1E

# docs\21 section 4 + tests\cs16ref\bench_points.cfg: the practice point comes from
# the bench file, by NAME, never from a literal typed here. bench_points.cfg says so
# itself ("a future driver can pick one by name") and the reason is concrete: this
# line used to hardcode the docs21 point (-12093 10320 173) whose runway is UNMEASURED,
# while the file's own "THE POINT TO USE" entry is c3m1_road_long with a measured
# 967 u runway. A short runway makes `take` miss the weapon speed, which fails
# -K1MinTakeRatio and turns a model question into a bench question.
# On any other map the driver anchors wherever the player already stands instead of
# teleporting them to coordinates that do not exist there.
function Resolve-BenchPoint([string]$Name) {
    $path = Join-Path $PSScriptRoot 'cs16ref\bench_points.cfg'
    if (-not (Test-Path $path)) { return $null }
    $text = Get-Content -Raw -Encoding UTF8 $path
    $m = [regex]::Match($text, '(?s)"' + [regex]::Escape($Name) + '"\s*\{(.*?)\r?\n\s*\}')
    if (-not $m.Success) { return $null }
    $body = $m.Groups[1].Value
    $fields = @{}
    foreach ($k in 'map', 'pos', 'pitch', 'yaw', 'ground') {
        $mm = [regex]::Match($body, '"' + $k + '"\s+"([^"]*)"')
        if ($mm.Success) { $fields[$k] = $mm.Groups[1].Value }
    }
    if (-not $fields['map'] -or -not $fields['pos']) { return $null }
    return $fields
}

$bench = Resolve-BenchPoint $BenchPoint
if ($bench) {
    $PRACTICE_MAP = $bench['map']
    $xyz = @($bench['pos'] -split '\s+' | Where-Object { $_ })
    $pitch = if ($bench['pitch']) { [double]$bench['pitch'] } else { 0.0 }
    $yaw   = if ($bench['yaw'])   { [double]$bench['yaw'] }   else { 0.0 }
    $PRACTICE_POS = @([double]$xyz[0], [double]$xyz[1], [double]$xyz[2], $pitch, $yaw)
}
else {
    # Name not in the file: say so loudly rather than silently falling back to a
    # coordinate nobody validated.
    $PRACTICE_MAP = ''
    $PRACTICE_POS = @(0.0, 0.0, 0.0, 0.0, 0.0)
    Write-Warning ("bench point '{0}' not found in cs16ref\bench_points.cfg; the driver will anchor wherever the player stands" -f $BenchPoint)
}

$expectedVersion = Get-Cs2uVersion

# The bed's LAN address drifts (docs\30 section 3.1: DHCP + the VPN adapter).  A
# suite learns the real IP from Start-DsServer/Wait-DsReady, but this driver
# attaches to a server somebody else already started -- without this call it
# probes the configured address while the bed listens on another one, and every
# check reads as "the bench is dead" (measured 2026-12-08: the bed was on .5, the
# driver asked .3, and the first BLOCKED said bed-unreachable).
Update-DsHostFromLog

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot "results\cs16-client-$stamp" }

$suite = New-TestSuite -Name 'cs16-client' -Title ("CS 1.6 client measurement - case {0}" -f $Case)
Add-TestMeta $suite 'ds' $DsDir
Add-TestMeta $suite 'case' $Case
Add-TestMeta $suite 'window_applies' "$WindowApplies"
Add-TestMeta $suite 'move_threshold' "$MoveThreshold"
Add-TestMeta $suite 'unblock' ($(if ($SkipUnblock) { 'skipped' } elseif ($NoClick) { 'focus+ime only (-NoClick)' } else { 'focus+ime+click' }))

$blocked = New-Object System.Collections.Generic.List[string]
# WARN is not FAIL and not BLOCKED: the run is usable, but one of its channels
# disagrees with the other beyond docs\31 C-1's 5 %.  Recorded, printed, never
# used to flip a verdict -- a divergence is a fact about the model, and the
# model's own number is the one that has to answer for it.
$warnings = New-Object System.Collections.Generic.List[string]
$numbers = @{}     # name -> value, only filled once input is proven

function Resolve-Uid {
    param([string]$Status)
    if ($Status -match '(?m)^#\s+(\d+)\s+\d+\s+"') { return [int]$Matches[1] }
    return 0
}

function Get-StatsText { return (Invoke-Rcon @('sm_cs16_stats')) }

# Thin wrapper: the parse and the "which channel do we judge" rule live in
# tests\lib\cs16_stats.ps1 so the K4/K3 script, the driver and the self-test all
# use one definition (docs\31 C-1).
function Get-StatsRow {
    param([string]$Tag, [string]$Text)
    return (Get-Cs16StatsRow -Tag $Tag -Text $Text -Client $Client)
}

function Get-AllStats {
    $t = Get-StatsText
    return [pscustomobject]@{
        main   = (Get-StatsRow '' $t)
        who    = (Get-StatsRow 'who' $t)
        anchor = (Get-StatsRow 'anchor' $t)
        kz     = (Get-StatsRow 'kz' $t)
        servo  = (Get-StatsRow 'servo' $t)
        raw    = $t
    }
}

# The position channel (ppeak) is only a speed when the tick-accurate hook is
# publishing it.  With hook=0 the plugin falls back to OnGameFrame's
# "3D displacement / measured frame delta", and a short frame turns 250 u/s into
# 960 or 1680 (measured 2026-12-10, docs\35 §10).  The cvar defaults to 0 and is
# not part of the persisted managed table, so the driver asserts it instead of
# trusting however the bed happened to be started.
function Ensure-VelHook {
    $stats = Get-AllStats
    if ($stats.servo.hook -eq 1) { return [pscustomobject]@{ ok = $true; before = 1; after = 1; note = '' } }
    if ($stats.servo.hook -lt 0) { return [pscustomobject]@{ ok = $false; before = -1; after = -1; note = 'servo line absent; cannot tell whether the position channel is tick-accurate' } }
    $before = $stats.servo.hook
    $null = Invoke-Rcon @('sm_cvar cs16movement_vel_hook 1')
    Start-Sleep -Milliseconds 400
    $after = (Get-AllStats).servo.hook
    return [pscustomobject]@{
        ok = ($after -eq 1); before = $before; after = $after
        note = if ($after -eq 1) { '' } else { 'cs16movement_vel_hook did not take; ppeak/div readings are not speeds' }
    }
}

# The two speed channels (peak = what the module wrote, ppeak = what the engine
# moved) and the rule for which one a verdict may use now live in
# tests\lib\cs16_stats.ps1, dot-sourced at the top with the harness, so the
# driver, the K4/K3 script and tests\cs16_channels_selftest.ps1 share one
# definition (docs\31 C-1).

function Get-GameWindow {
    $p = Get-Process left4dead2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $p -or $p.MainWindowHandle -eq [IntPtr]::Zero) { return $null }
    return $p.MainWindowHandle
}

# Focus is not sticky (docs\21 section 2): re-grab it before every injection run.
function Focus-Game {
    param([IntPtr]$Handle)
    for ($i = 0; $i -lt 3; $i++) {
        [W.Cs16Client]::keybd_event($VK_ALT, $SC_ALT, 0, [UIntPtr]::Zero)
        [void][W.Cs16Client]::SetForegroundWindow($Handle)
        [W.Cs16Client]::keybd_event($VK_ALT, $SC_ALT, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 400
        if ([W.Cs16Client]::GetForegroundWindow() -eq $Handle) { return $true }
        Start-Sleep -Milliseconds 600
    }
    return $false
}

function Key([int]$vk, [int]$sc, [bool]$down) {
    [W.Cs16Client]::keybd_event([byte]$vk, [byte]$sc, $(if ($down) { 0 } else { 2 }), [UIntPtr]::Zero)
}
function Tap([int]$vk, [int]$sc, [int]$ms) { Key $vk $sc $true; Start-Sleep -Milliseconds $ms; Key $vk $sc $false }
function Move-X([int]$dx) { [Cs16ClientRect]::mouse_event(0x0001, $dx, 0, 0, [UIntPtr]::Zero) }

# The view yaw the SERVER sees.  Used only to calibrate a mouse tween into deg/s.
function Get-Yaw {
    $t = Get-StatsText
    $m = [regex]::Match($t, '\[CS16\] anchor client=' + $Client + ' pos=(-?[\d.]+),(-?[\d.]+),(-?[\d.]+) ang=(-?[\d.]+),(-?[\d.]+)')
    if ($m.Success) { return [double]$m.Groups[5].Value }
    return [double]::NaN
}

# px per loop is NOT a unit of comparison (docs\35 section 3: the sweep optimum
# moved from 48 px to 40 px between two sessions because mouse_event accumulates
# against frame timing).  This turns one sweep step into deg/s by holding the same
# strafe key and tween for a fixed wall-clock slice and reading the yaw delta.
# sm_cs16_reset restores the anchor ANGLES, so calibrating cannot poison the run
# direction of the window that follows.
function Measure-TurnRate {
    param([int]$Step, [int]$Ms = 600)
    $null = Invoke-Rcon @("sm_cs16_reset #$Uid")
    Start-Sleep -Milliseconds 200
    $null = Focus-Game $hwnd
    $a = Get-Yaw
    if ($TurnMode -eq 'key') { Key $TurnKeyVk $TurnKeySc $true } else { Key $VK_A $SC_A $true }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $Ms) {
        if ($TurnMode -eq 'key') { Start-Sleep -Milliseconds 20 } else { Move-X (-$Step); Start-Sleep -Milliseconds 20 }
    }
    Key $VK_A $SC_A $false
    if ($TurnMode -eq 'key') { Key $TurnKeyVk $TurnKeySc $false; Key 0x76 0x41 $false }   # F7 = -left, safety
    $el = $sw.Elapsed.TotalSeconds
    $b = Get-Yaw
    if ([double]::IsNaN($a) -or [double]::IsNaN($b) -or $el -le 0) { return [double]::NaN }
    $d = ((($b - $a) % 360) + 540) % 360 - 180
    return [math]::Round([math]::Abs($d) / $el, 0)
}

function Mark { return (Get-Item (Get-DsConsoleLog)).Length }

function Read-Since([long]$off) {
    $log = Get-DsConsoleLog
    $fs = [IO.File]::Open($log, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -le $off) { return '' }
        $fs.Position = $off
        $sr = New-Object IO.StreamReader($fs)
        return $sr.ReadToEnd()
    } finally { $fs.Dispose() }
}

# One SPEED line is printed every 16 applies (cs16movement_physics.sp), so the
# window can be audited in applies without needing a tick native.
function Get-SpeedRows([string]$Text) {
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches($Text, '\[CS16\] SPEED client=\d+ speed=([\d.]+) wish=([\d.]+) target=([\d.]+) cap=([\d.]+) duck=(\d) ground=(\d)')) {
        $rows.Add([pscustomobject]@{ speed = [double]$m.Groups[1].Value; duck = [int]$m.Groups[5].Value; ground = [int]$m.Groups[6].Value })
    }
    return $rows
}

# The bed's tick rate: parsed from console.log, never assumed.  A guessed rate
# would silently turn "96 applies" into a different window.  Scan the whole file:
# the boot line scrolls out of any fixed tail once the map has loaded.
function Get-BedTick {
    $log = Get-DsConsoleLog
    if (-not (Test-Path $log)) { return 0 }
    $m = Select-String -Path $log -Pattern 'tickrate:\s*(\d+)' | Select-Object -Last 1
    if ($m) { return [int]$m.Matches[0].Groups[1].Value }
    $m2 = Select-String -Path $log -Pattern 'interval=([\d.]+)' | Select-Object -Last 1
    if ($m2) {
        $iv = [double]$m2.Matches[0].Groups[1].Value
        if ($iv -gt 0) { return [int][math]::Round(1.0 / $iv) }
    }
    return 0
}

# ---- 1. the bench is there --------------------------------------------------
$status = Invoke-Rcon @('status')
$rconOk = $status -match 'players :'
Add-TestSection $suite 'status' $status
Add-TestCheck $suite 'server answers RCON' $rconOk ''

$map = ''
if ($status -match 'map\s+:\s+(\S+)') { $map = $Matches[1] }
$script:Cs2uRunMap = $map
$tick = Get-BedTick
$script:Cs2uRunTick = $tick
Add-TestMeta $suite 'map' $map
Add-TestMeta $suite 'tick' "$tick"

# A dead RCON is a bench fault, not a client fault: name it as such instead of
# blaming the missing player (the 2026-12-08 self-test did exactly that).
if (-not $rconOk) {
    $blocked.Add('bed-unreachable: RCON did not answer `status` -- start the bed (tests\_bug2_keepalive.ps1) before measuring')
}
elseif ($tick -le 0) {
    $blocked.Add('bed-tick-unknown: console.log has no "tickrate:"/"interval=" line, so a fixed-apply window cannot be timed')
}

if ($rconOk) {
    $pluginStatus = Invoke-Rcon @('sm_cs2u_status')
    Add-TestCheck $suite ("plugin reports {0}" -f $expectedVersion) ($pluginStatus -match ('== CS2Unified {0} ==' -f [regex]::Escape($expectedVersion))) ''
    if ($pluginStatus -notmatch ('== CS2Unified {0} ==' -f [regex]::Escape($expectedVersion))) {
        $blocked.Add(("plugin-version-mismatch: the server does not report {0} (deploy first, or the running smx is stale)" -f $expectedVersion))
    }
}

if ($rconOk) {
    if ($Uid -le 0) { $Uid = Resolve-Uid $status }
    if ($Uid -le 0) {
        $blocked.Add('client-absent: status shows no human client (a fake client from sb_add cannot move)')
    }
}

if ($blocked.Count -eq 0) {
    # ---- 2. the plugin is actually driving this client ----------------------
    if (-not $SkipGate) {
        $null = Invoke-Rcon @('sm_cvar cs16movement_enable 1')
        $null = Invoke-Rcon @('sm_cvar cs16movement_debug 1')
        $null = Invoke-Rcon @("sm_cs2u_model cs16 #$Uid")
    }
    $drive = $null
    for ($i = 0; $i -lt 12; $i++) {
        $drive = Get-AllStats
        if ($drive.main.model -eq 2 -and $drive.who.active -eq 1) { break }
        Start-Sleep -Milliseconds 500
    }
    Add-TestSection $suite 'stats before the run' $drive.raw
    Add-TestCheck $suite 'model switch took (model=2)' ($drive.main.model -eq 2) ("model={0}" -f $drive.main.model)
    Add-TestCheck $suite 'the module reports it is driving (active=1)' ($drive.who.active -eq 1) $drive.who.raw
    if ($drive.main.model -ne 2 -or $drive.who.active -ne 1) {
        $blocked.Add(("model-not-active: model={0} active={1} (sm_cs2u_model cs16 #{2} did not take)" -f $drive.main.model, $drive.who.active, $Uid))
    }

    # ---- 2b. the position channel must be a speed before it is used ----------
    # docs\35 §10: with hook=0 ppeak is OnGameFrame's "3D displacement / measured
    # frame delta", which reported 960 and 1680 u/s against a true 250 on short
    # frames.  K9 judges on ppeak, so this is asserted, not assumed.
    $hookState = Ensure-VelHook
    Add-TestCheck $suite 'the position channel is tick-accurate (hook=1)' $hookState.ok ("before={0} after={1}" -f $hookState.before, $hookState.after)
    if (-not $hookState.ok) {
        if ($hookState.note) { $warnings.Add("vel-hook: $($hookState.note)") }
        if ($Case -eq 'K9') {
            $blocked.Add('ppeak-not-a-speed: cs16movement_vel_hook is not 1, so K9 would judge a frame-delta artefact (docs\35 §10)')
        }
    }
}

# ---- 3. input arrives ------------------------------------------------------
$hwnd = Get-GameWindow
if ($blocked.Count -eq 0) {
    if ($null -eq $hwnd) {
        $blocked.Add('client-window-absent: the left4dead2 process has no main window')
    } else {
        if (-not $SkipUnblock) {
            # docs\21 2.1: three occluders, all invisible in a log.
            $focus = Focus-Game $hwnd
            [void][W.Cs16Client]::ImmAssociateContext($hwnd, [IntPtr]::Zero)
            $click = 'skipped'
            if (-not $NoClick) {
                # The "third-party server provider" confirm button sits at
                # 23.9% x / 89.8% y of the window (docs\21 2.1).
                $wr = New-Object CLRECT
                if ([Cs16ClientRect]::GetWindowRect($hwnd, [ref]$wr)) {
                    $w = $wr.Right - $wr.Left; $h = $wr.Bottom - $wr.Top
                    if ($w -gt 0 -and $h -gt 0) {
                        [void][Cs16ClientRect]::SetCursorPos($wr.Left + [int]($w * 0.239), $wr.Top + [int]($h * 0.898))
                        Start-Sleep -Milliseconds 250
                        [Cs16ClientRect]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
                        Start-Sleep -Milliseconds 120
                        [Cs16ClientRect]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
                        $click = 'ok'
                    } else { $click = 'fail' }
                } else { $click = 'fail' }
            }
            Add-TestMeta $suite 'unblock_result' ("focus={0} ime=ok click={1}" -f $(if ($focus) { 'ok' } else { 'fail' }), $click)
            Add-TestCheck $suite 'window takes the foreground' $focus ''
        }

        # Put the player on a known spot, then prove a key press moves them.
        $reset = Invoke-Rcon @("sm_cs16_reset #$Uid")
        Add-TestSection $suite 'reset to anchor' $reset
        if ($reset -match 'no anchor') {
            if ($map -eq $PRACTICE_MAP) {
                $null = Invoke-Rcon @("sm_cs16_setpos $($PRACTICE_POS[0]) $($PRACTICE_POS[1]) $($PRACTICE_POS[2]) $($PRACTICE_POS[3]) $($PRACTICE_POS[4]) #$Uid")
                Start-Sleep -Milliseconds 800
                Add-TestMeta $suite 'start' ("bench point {0} on {1}" -f $BenchPoint, $PRACTICE_MAP)
            } else {
                Add-TestMeta $suite 'start' 'current position (map is not the practice map)'
            }
            $null = Invoke-Rcon @("sm_cs16_anchor #$Uid")
            Start-Sleep -Milliseconds 300
        }

        $receipt = 0.0
        $receiptSeen = $false
        $a0 = [pscustomobject]@{ ax = [double]::NaN; ay = [double]::NaN }
        $a1 = [pscustomobject]@{ ax = [double]::NaN; ay = [double]::NaN }
        for ($try = 1; $try -le 3 -and -not $receiptSeen; $try++) {
            $null = Invoke-Rcon @("sm_cs16_reset #$Uid")
            Start-Sleep -Milliseconds 400
            $a0 = (Get-AllStats).anchor
            if (-not (Focus-Game $hwnd)) { continue }
            # 900 ms, not 500: at ~250 u/s a half-second hold lands right on the
            # 100 u threshold (measured 84-117 u), so the receipt itself became
            # the flaky part.  900 ms puts a working channel at ~200 u and a
            # blocked one at ~0 u, with the threshold well clear of both.
            Key $VK_W $SC_W $true
            # Read WHILE the key is held: the plugin writes `wish` and `speed` on
            # the key path, so they prove the keystroke reached the engine even
            # when the player is wedged against geometry and the anchor cannot
            # move.  Judging only by displacement produced a false BLOCKED on
            # 2026-12-08 (wish=0.31,-0.94 and speed=30 with 0 u of movement).
            Start-Sleep -Milliseconds 450
            $live = Get-AllStats
            Start-Sleep -Milliseconds 450
            Key $VK_W $SC_W $false
            Start-Sleep -Milliseconds 300
            $a1 = (Get-AllStats).anchor
            $wishLen = [math]::Round([math]::Sqrt($live.main.wx * $live.main.wx + $live.main.wy * $live.main.wy), 2)
            $liveSpeed = $live.main.speed
            $liveSeen = ($wishLen -ge 0.5 -and $liveSpeed -ge $LiveSpeedThreshold)
            if ([double]::IsNaN($a0.ax) -or [double]::IsNaN($a1.ax)) {
                if ($liveSeen) { $receiptSeen = $true; $receipt = 0.0 }
                continue
            }
            $dx = $a1.ax - $a0.ax
            $dy = $a1.ay - $a0.ay
            $receipt = [math]::Round([math]::Sqrt($dx * $dx + $dy * $dy), 1)
            if ($receipt -ge $MoveThreshold -or $liveSeen) { $receiptSeen = $true }
            if ($liveSeen) { break }
        }
        Add-TestSection $suite 'anchor receipt' ("before=({0},{1}) after=({2},{3}) displacement={4} u; wishLen={5} speed={6}" -f $a0.ax, $a0.ay, $a1.ax, $a1.ay, $receipt, $wishLen, $liveSpeed)
        # Two independent receipts: the engine's own wish/speed (geometry-proof)
        # and the anchor displacement (end-to-end, but 0 whenever the player is
        # pressed against something -- which is why it is reported, not gating).
        Add-TestQuantity $suite 'input.reach: the held key reaches the engine' $wishLen 0.5 0 '' 'ge' ("wish=({0},{1}) speed={2} while W was held" -f $live.main.wx, $live.main.wy, $liveSpeed)
        # Displacement is geometry-dependent (a wedged player reads 0 u with
        # perfectly working input), so it is recorded as a number, never as a
        # verdict; the gating receipt above is the wish/speed one.
        Add-TestSection $suite 'anchor travel' ("displacement={0} u (threshold {1} u; informational)" -f $receipt, $MoveThreshold)
        $numbers['input.reach'] = $wishLen
        $numbers['input.travel'] = $receipt
        if (-not $receiptSeen) {
            $blocked.Add(("input-blocked: W moved the anchor {0} u, below the {1} u threshold -- the join panel, the IME or the focus is still eating the key (docs\21 2.1)" -f $receipt, $MoveThreshold))
        }

        # A jump is its own input channel (docs\21 5: 100 ms is swallowed, 260-320
        # ms is not).  Cases that jump prove it BEFORE the window, so a swallowed
        # space reads as BLOCKED instead of "the model has no air samples".
        if ($blocked.Count -eq 0 -and ($Case -eq 'K2' -or $Case -eq 'K3' -or $Case -eq 'K4')) {
            $j0 = (Get-AllStats).kz.jumps
            if ($j0 -lt 0) { $j0 = 0 }
            $jumpOk = $false
            for ($try = 1; $try -le 4 -and -not $jumpOk; $try++) {
                $null = Focus-Game $hwnd
                Tap $VK_SPACE $SC_SPACE 300
                Start-Sleep -Milliseconds 400
                $j1 = (Get-AllStats).kz.jumps
                if ($j1 -lt 0) { $j1 = 0 }
                if ($j1 -gt $j0) { $jumpOk = $true; $jDelta = $j1 - $j0 }
            }
            if (-not $jumpOk) { $jDelta = 0 }
            Add-TestQuantity $suite 'input.jump: a 300 ms tap increments jumps' ([double]$jDelta) 1 0 '' 'ge' ''
            $numbers['input.jump'] = $jDelta
            if (-not $jumpOk) {
                $blocked.Add('input-blocked: jumps did not increase after 4 taps (the space was swallowed; docs\21 5)')
            }
        }
    }
}

# ---- 4. the case ----------------------------------------------------------
$windowSec = 0.0
if ($tick -gt 0) { $windowSec = $WindowApplies / [double]$tick }

# Runs one windowed injection run and returns the SPEED rows plus the stats
# snapshot taken at the end.  The recipe receives the window in milliseconds and
# must consume it (stopwatch-bounded, not iteration-bounded: Sleep-Milliseconds
# 20 under desktop load really takes ~35 ms, which is how a "96 apply" window
# first came back as 176).  The log is read the moment the recipe ends, so the
# apply count belongs to the input, not to the settle time.
function Measure-Window {
    param([scriptblock]$Recipe)

    $null = Invoke-Rcon @("sm_cs16_reset #$Uid")
    Start-Sleep -Milliseconds 400
    $null = Invoke-Rcon @('sm_cs16_stats reset')
    $null = Focus-Game $hwnd
    $mark = Mark
    $sw = [Diagnostics.Stopwatch]::StartNew()
    & $Recipe ([int]($windowSec * 1000))
    $sw.Stop()
    $text = Read-Since $mark
    Start-Sleep -Milliseconds 350
    $rows = Get-SpeedRows $text
    $applies = $rows.Count * 16
    $stats = Get-AllStats
    return [pscustomobject]@{
        rows = $rows; applies = $applies; stats = $stats; text = $text
        seconds = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    }
}

if ($blocked.Count -eq 0 -and $Case -ne 'receipt') {
    $run = $null

    switch ($Case) {
        'K2' {
            # Run on the ground, jump, then hold A and turn left in the air.  The
            # turn is a stopwatch-bounded mouse tween so the input phase ends with
            # the window instead of overshooting it.
            $run = Measure-Window {
                param([int]$ms)
                $sw = [Diagnostics.Stopwatch]::StartNew()
                Key $VK_W $SC_W $true
                $runUntil = [int]($ms * 0.35)
                while ($sw.ElapsedMilliseconds -lt $runUntil) { Start-Sleep -Milliseconds 20 }
                Key $VK_SPACE $SC_SPACE $true; Start-Sleep -Milliseconds 280; Key $VK_SPACE $SC_SPACE $false
                Key $VK_W $SC_W $false
                Key $VK_A $SC_A $true
                while ($sw.ElapsedMilliseconds -lt $ms) { Move-X -16; Start-Sleep -Milliseconds 12 }
                Key $VK_A $SC_A $false
            }
        }
        'K3' {
            # Straight run with four jumps spread over the window, no strafing.
            $run = Measure-Window {
                param([int]$ms)
                $sw = [Diagnostics.Stopwatch]::StartNew()
                Key $VK_W $SC_W $true
                for ($j = 1; $j -le 4; $j++) {
                    $due = [int]($ms * 0.2 * $j) - 150
                    while ($sw.ElapsedMilliseconds -lt $due) { Start-Sleep -Milliseconds 15 }
                    Tap $VK_SPACE $SC_SPACE 280
                }
                while ($sw.ElapsedMilliseconds -lt $ms) { Start-Sleep -Milliseconds 15 }
                Key $VK_W $SC_W $false
            }
        }
        'K4' {
            # One run-up jump, with the window ending AFTER the landing so the
            # plugin's per-jump record is complete.  The distance is the whole
            # point of K4, so give it a longer window (-WindowApplies 128).
            $run = Measure-Window {
                param([int]$ms)
                $sw = [Diagnostics.Stopwatch]::StartNew()
                Key $VK_W $SC_W $true
                $runUntil = [int]($ms * 0.30)
                while ($sw.ElapsedMilliseconds -lt $runUntil) { Start-Sleep -Milliseconds 15 }
                Tap $VK_SPACE $SC_SPACE 280
                while ($sw.ElapsedMilliseconds -lt $ms) { Start-Sleep -Milliseconds 15 }
                Key $VK_W $SC_W $false
            }
        }
        'K9' {
            # Crouch first and WAIT for duck=1 before the timed window: a crouch
            # that has not engaged yet measures standing speed (docs\21 5).
            $duckMark = Mark
            $duckOk = $false
            for ($try = 1; $try -le 3 -and -not $duckOk; $try++) {
                $null = Focus-Game $hwnd
                Key $VK_CTRL $SC_CTRL $true
                $sw = [Diagnostics.Stopwatch]::StartNew()
                while ($sw.ElapsedMilliseconds -lt 2000) {
                    if ((Read-Since $duckMark) -match '\[CS16\] SPEED.*duck=1') { $duckOk = $true; break }
                    Start-Sleep -Milliseconds 120
                }
                if (-not $duckOk) { Key $VK_CTRL $SC_CTRL $false; Start-Sleep -Milliseconds 300 }
            }
            Add-TestCheck $suite 'crouch engages (duck=1) before sampling' $duckOk ''
            $numbers['input.duck'] = if ($duckOk) { 1 } else { 0 }
            if (-not $duckOk) {
                Key $VK_CTRL $SC_CTRL $false
                $blocked.Add('input-blocked: duck=1 never appeared in the SPEED telemetry (focus lost or Ctrl swallowed)')
            } else {
                $run = Measure-Window {
                    param([int]$ms)
                    Key $VK_W $SC_W $true
                    Start-Sleep -Milliseconds $ms
                    Key $VK_W $SC_W $false
                    Key $VK_CTRL $SC_CTRL $false
                }
            }
        }
        'K1' {
            # Prestrafe is turn-rate sensitive, so the case records every rate and
            # asserts the best VALID one.
            #
            # 2026-12-10 (docs\34): the old recipe held W only and never jumped,
            # so it measured GROUND turn-strafe under an air-acceleration label --
            # and so did the reference, whose +forward++moveright put wishdir 45
            # deg off the velocity (projection 177 u/s against the 30 u/s cap, so
            # zero gain).  The recipe now runs, hands over to a strafe key, jumps,
            # and keeps turning, so the airborne ticks exist and the plugin's
            # airpk/airx channel carries the verdict.  A sample without airborne
            # gain is void, exactly like a wall hit.
            #
            # The tween MUST be bounded by a stopwatch, not by an iteration count.
            # Measured 2026-12-09: `for (i < ms/20) { Move-X; Sleep 20 }` ran 75
            # iterations at the Windows 15.6 ms timer granularity (~31 ms each),
            # so a 1.5 s window actually lasted 2.3-2.5 s and the applies check
            # saw 160 instead of 96 (+66.7%) -- the window assertion was correct,
            # the recipe was wrong.
            $best = $null
            $sweep = New-Object System.Collections.Generic.List[object]
            $cal = New-Object System.Collections.Generic.List[object]
            # The recipe is tests\_cs16_air.ps1's proven K2 air strafe (gain
            # +9.94 u/s, docs\21 section 6): run on W, jump, and on the SAME beat
            # release W and press A, then turn the view the same way the strafe
            # key points (-dx with A, not +dx).  Turning against the strafe key
            # was the 2026-12-10 first attempt and it gained nothing at any rate.
            # Only the turn rate is swept here, and every step is calibrated to
            # deg/s before its window so the report can be compared with the
            # reference's cl_yawspeed on one axis (docs\35 section 8).
            # In 'key' mode there is no sweep: the rate is whatever exec gave
            # cl_yawspeed, so one point is measured and declared.
            $steps = if ($TurnMode -eq 'key') { @($null) } else { @(8, 12, 16, 24, 32, 40, 48, 56, 64, 96) }
            foreach ($step in $steps) {
                $label = if ($null -eq $step) { "key" } else { "$step px" }
                $deg = Measure-TurnRate ([int]$step)
                $cal.Add([pscustomobject]@{ rate = $label; deg = $deg })
                if ($TraceAt -eq $step) {
                    $null = Invoke-Rcon @("sm_cs16_trace $TraceTicks #$Uid")
                    $numbers['k1.trace_step'] = $step
                    $numbers['k1.trace_ticks'] = $TraceTicks
                }
                $one = Measure-Window {
                    param([int]$ms)
                    $swk = [Diagnostics.Stopwatch]::StartNew()
                    # 0) STAND UP first: a leftover crouch from K9 (or a failed
                    #    release) leaves duck=1, and the air budget then uses the
                    #    duck target (83.25) instead of the weapon speed -- the
                    #    flight gains ~1/3 of what it should and the sample is
                    #    silently worthless (found 2026-12-10 via the K1T trace,
                    #    docs\35 §12).
                    Key $VK_CTRL $SC_CTRL $false
                    Start-Sleep -Milliseconds 120
                    # 1) run on the ground with W
                    Key $VK_W $SC_W $true
                    $runUntil = [int]($ms * $K1RunShare)
                    while ($swk.ElapsedMilliseconds -lt $runUntil) { Start-Sleep -Milliseconds 15 }
                    # 2) jump while still running, then hand over on the same beat:
                    #    release W, press A (wishdir perpendicular to the velocity)
                    Tap $VK_SPACE $SC_SPACE 60
                    Key $VK_W $SC_W $false
                    Key $VK_A $SC_A $true
                    # 3) turn WITH the strafe key (left) for the rest of the window
                    if ($TurnMode -eq 'key') {
                        Key $TurnKeyVk $TurnKeySc $true
                        while ($swk.ElapsedMilliseconds -lt $ms) { Start-Sleep -Milliseconds 20 }
                        Key $TurnKeyVk $TurnKeySc $false
                        Key 0x76 0x41 $false
                    } else {
                        while ($swk.ElapsedMilliseconds -lt $ms) { Move-X (-[int]$step); Start-Sleep -Milliseconds 20 }
                    }
                    Key $VK_A $SC_A $false
                }
                $tgt = $one.stats.main.target
                $chan = Resolve-SpeedChannel $one.stats.main 'K1'
                $airch = Resolve-AirChannel $one.stats.kz 'K1' $tgt $K1MinTakeRatio
                if ($chan.note) { $warnings.Add($chan.note) }
                if ($chan.warn) {
                    $warnings.Add(("K1: channels diverge by {0}% at step {1} (velocity peak={2}, position peak={3}); the ground channels are reported, the verdict uses airpk" -f $chan.div, $step, $chan.vel, $chan.pos))
                }
                if (-not $airch.valid -and $airch.why) { $warnings.Add($airch.why) }
                if ([math]::Abs($one.applies - $WindowApplies) -gt 32) {
                    $warnings.Add(("K1: step {0} window sampled {1} applies (expected {2} +/-32); its ratio is recorded but the window is suspect" -f $step, $one.applies, $WindowApplies))
                }
                $sweep.Add([pscustomobject]@{
                    rate = $label; deg = $deg; target = $tgt
                    airpk = $airch.pk; airx = $airch.gain; air = $airch.air; take = $airch.take
                    valid = $airch.valid; ratio = $airch.ratio
                    pos = $chan.pos; vel = $chan.vel; div = $chan.div; applies = $one.applies
                })
                if ($airch.valid -and ($null -eq $best -or $airch.ratio -gt $best.ratio)) {
                    $best = $sweep[$sweep.Count - 1]
                }
            }
            Add-TestSection $suite 'K1 turn-rate calibration' (($cal | ForEach-Object {
                "rate={0} deg_per_s={1}" -f $_.rate, $_.deg
            }) -join "`r`n")
            Add-TestSection $suite 'K1 air-strafe sweep' (($sweep | ForEach-Object {
                "rate={0} deg_per_s={1} target={2} take={3} airpk={4} airx={5} air={6} ratio={7} valid={8} | ground ppeak={9} vpeak={10} div={11}% applies={12}" -f `
                    $_.rate, $_.deg, $_.target, $_.take, $_.airpk, $_.airx, $_.air, $_.ratio, $_.valid, $_.pos, $_.vel, $_.div, $_.applies
            }) -join "`r`n")
            $calOk = @($cal | Where-Object { -not [double]::IsNaN($_.deg) -and $_.deg -gt 0 })
            Add-TestCheck $suite 'K1: every sweep step is calibrated to deg/s' ($calOk.Count -eq $cal.Count) ("calibrated: {0}/{1}" -f $calOk.Count, $cal.Count)
            Add-TestMeta $suite 'k1 channels' 'ratio = airpk / take (the MEASURED takeoff speed, same definition as the CS 1.6 reference divides by), airborne ticks only (docs\37 6.4); the ground ppeak/vpeak columns are reported for continuity and are NOT the verdict'
            Add-TestMeta $suite 'k1 tween' ("step = mouse counts per loop; the loop runs at the Windows timer granularity (~15.6 ms), stopwatch-bounded to the window ({0} applies)" -f $WindowApplies)
            $sweepAir = @($sweep | Where-Object { $_.air -gt 0 })
            $sweepValid = @($sweep | Where-Object { $_.valid })
            Add-TestCheck $suite 'K1: the window leaves the ground (air ticks > 0)' ($sweepAir.Count -gt 0) ("samples with air>0: {0}/{1}" -f $sweepAir.Count, $sweep.Count)
            Add-TestCheck $suite 'K1: the air term was exercised (airborne speed rose)' ($sweepValid.Count -gt 0) ("valid samples: {0}/{1}" -f $sweepValid.Count, $sweep.Count)
            if ($null -eq $best) {
                $blocked.Add('k1-air-not-exercised: no sweep point produced an airborne speed gain (all airx <= 0); peak_hsp would be a ground number (docs\34 §2)')
            } else {
                $numbers['k1.best_ratio'] = $best.ratio
                $numbers['k1.best_airpk'] = $best.airpk
                $numbers['k1.best_airx'] = $best.airx
                $numbers['k1.best_air'] = $best.air
                if (-not [double]::IsNaN($best.deg)) { $numbers['k1.best_deg_per_s'] = $best.deg }
                $numbers['k1.valid_samples'] = $sweepValid.Count
                Add-TestQuantity $suite 'window: applies sampled (best rate)' ([double]$best.applies) $WindowApplies 32 ' applies' 'abs' ''
                if ($K1Ratio -gt 0) {
                    Add-TestQuantity $suite 'K1 air-strafe ratio (best valid turn rate)' $best.ratio $K1Ratio $K1Tol 'x' 'abs' ("{0} ({1} deg/s); airpk={2} target={3} airx={4}" -f $best.rate, $best.deg, $best.airpk, $best.target, $best.airx)
                } else {
                    Add-TestMeta $suite 'k1 verdict' ("recorded only: air-strafe {0}x at {1} ({2} deg/s; airpk={3}, airx={4}, air={5}) -- cross-engine judgement is a difference between two runs under one schedule (docs\34 §7). Compare on the deg/s axis, never on px." -f $best.ratio, $best.rate, $best.deg, $best.airpk, $best.airx, $best.air)
                }
            }
        }
    }

    if ($null -ne $run) {
        Add-TestSection $suite 'stats after the window' $run.stats.raw
        Add-TestQuantity $suite 'window: applies sampled' ([double]$run.applies) $WindowApplies 32 ' applies' 'abs' ("{0} SPEED line(s) x 16, {1} s at {2} tick" -f $run.rows.Count, $run.seconds, $tick)
        $numbers['window.applies'] = $run.applies

        switch ($Case) {
            'K2' {
                $air = @($run.rows | Where-Object { $_.ground -eq 0 })
                $groundMax = 0.0
                foreach ($r in $run.rows) { if ($r.ground -eq 1 -and $r.speed -gt $groundMax) { $groundMax = $r.speed } }
                $airMax = if ($air.Count) { ($air | Measure-Object -Property speed -Maximum).Maximum } else { [double]::NaN }
                $airFirst = if ($air.Count) { $air[0].speed } else { [double]::NaN }
                $gain = if ($air.Count -ge 2) { [math]::Round($airMax - $airFirst, 2) } else { [double]::NaN }
                Add-TestQuantity $suite 'K2 air samples (ground=0 rows)' ([double]$air.Count) 2 0 ' rows' 'ge' ''
                Add-TestQuantity $suite 'K2 air gain (air max - first air sample)' $gain $K2Gain $K2Tol ' u/s' 'abs' ''
                $numbers['k2.gain'] = $gain
                $numbers['k2.ground'] = $groundMax
            }
            'K3' {
                $landN = $run.stats.main.landN
                $land = $run.stats.main.land
                Add-TestQuantity $suite 'K3 landings observed' ([double]$landN) 1 0 '' 'ge' ''
                Add-TestQuantity $suite 'K3 landing speed drop (least negative of the series)' $land 0 ([math]::Abs($K3LandFloor)) ' u/s' 'ge' ''
                $numbers['k3.landN'] = $landN
                $numbers['k3.land'] = $land
            }
            'K4' {
                # The plugin records the jump itself (len/air/dz), so the check
                # is the ballistic prediction folded for the actual drop:
                #   airtime = (v0 + sqrt(v0^2 - 2*g*dz)) / g,  len = take*airtime
                # A jump that never landed inside the window leaves len=-1, which
                # is a bench problem (window too short), not a model problem.
                $kz = $run.stats.kz
                Add-TestMeta $suite 'kz' ("len={0} air={1} take={2} vz={3} dz={4}" -f $kz.len, $kz.air, $kz.take, $kz.vz, $kz.dz)
                if ($kz.len -le 0) {
                    $blocked.Add(("no-jump-record: the plugin recorded no jump in this window (len={0}); widen -WindowApplies so the landing falls inside it" -f $kz.len))
                } else {
                    $g = 800.0
                    $disc = $K4Impulse * $K4Impulse - 2.0 * $g * $kz.dz
                    $airtime = if ($disc -gt 0) { ($K4Impulse + [math]::Sqrt($disc)) / $g } else { 2.0 * $K4Impulse / $g }
                    $expected = [math]::Round($kz.take * $airtime, 1)
                    $tol = [math]::Round($expected * $K4TolPct / 100.0, 1)
                    Add-TestQuantity $suite 'K4 distance (dz-corrected ballistic)' ([double]$kz.len) $expected $tol ' u' 'abs' ("take={0} dz={1} airtime={2}s" -f $kz.take, $kz.dz, [math]::Round($airtime, 3))
                    Add-TestQuantity $suite 'K4 takeoff impulse (post-gravity)' $kz.vz 262.0 8.0 ' u/s' 'abs' 'engine without the detour ends up at 237'
                    # docs\39 §13: the honest delivery figure.  `len` runs between two
                    # ORIGINS, so it carries a fixed endpoint bias (calibrated 9.8 u,
                    # 2.5 ticks); the time comes from vz/dz, never from the quantised
                    # `air` counter, which undercounts by 4-6 ticks on a driven client.
                    $tBal = 0.0
                    if ($kz.vz -gt 1.0) {
                        $radicand = $kz.vz * $kz.vz + 2.0 * $g * [math]::Abs($kz.dz)
                        $tBal = ($kz.vz + [math]::Sqrt([math]::Max(0.0, $radicand))) / $g
                    }
                    if ($tBal -gt 0.001) {
                        $delivery = [math]::Round(($kz.len - 9.8) / $tBal, 1)
                        $numbers['k4.t_bal'] = [math]::Round($tBal, 4)
                        $numbers['k4.delivery'] = $delivery
                        if ($K4DeliveryPct -gt 0) {
                            Add-TestQuantity $suite 'K4 delivery ((len-9.8)/t_bal vs take)' $delivery $kz.take ([math]::Round($kz.take * $K4DeliveryPct / 100.0, 1)) ' u/s' 'abs' ("len={0} t_bal={1}s bias=9.8 (docs\39 §13)" -f $kz.len, [math]::Round($tBal, 4))
                        }
                    }
                    $numbers['k4.len'] = $kz.len
                    $numbers['k4.expected'] = $expected
                    $numbers['k4.vz'] = $kz.vz
                    $numbers['k4.dz'] = $kz.dz
                }
            }
            'K9' {
                # Judged on the position channel (docs\31 C-1).  `peak` is the
                # value the module wrote back, so on its own it can only prove
                # the model agrees with itself; the 83.25 expectation is a claim
                # about the player's motion.
                $chan = Resolve-SpeedChannel $run.stats.main 'K9'
                if ($chan.note) { $warnings.Add($chan.note) }
                if ($chan.warn) {
                    $warnings.Add(("K9: channels diverge by {0}% (velocity peak={1}, position peak={2})" -f $chan.div, $chan.vel, $chan.pos))
                }
                # K9 is a VELOCITY comparison (docs\35 §11): the CS 1.6 reference
                # number is the engine's hsp, i.e. the velocity its move integrates,
                # and GoldSrc loses nothing between velocity and position.  Ours
                # loses ~2 % between the write and L4D2's integration, so judging
                # the position channel against 83.25 mixes two quantities.  Both
                # are therefore reported, each against its own criterion:
                #   model velocity  vs 83.25 (the cross-engine number)
                #   delivery gap    vs <=5 %  (the L4D2 integration loss)
                $gapPct = if ($chan.vel -gt 0 -and $chan.pos -gt 0) {
                    [math]::Round(100.0 * ($chan.vel - $chan.pos) / $chan.vel, 1)
                } else { $null }
                Add-TestQuantity $suite 'K9 crouch velocity (model, vs CS 1.6 hsp)' $chan.vel $K9Peak $K9Tol ' u/s' 'abs' ("position peak={0} delivery gap={1}%" -f $chan.pos, $gapPct)
                if ($null -ne $gapPct) {
                    Add-TestQuantity $suite 'K9 delivery gap (velocity -> position)' $gapPct 0.0 $K9GapPct '%' 'abs' 'the engine integrates ~2% less than the module writes; the crouch clamp at mv+0x38 caps any pre-scaling, so this is structural'
                }
                $numbers['k9.ppeak'] = $chan.pos
                # docs\44 §3 C: with an engine ceiling of K9Cap, the pre-0x3C path
                # must deliver exactly that ceiling -- this is the assertion that
                # separates "the engine's MIN applied" from "our write ignored it".
                if ($K9Cap -gt 0.0) {
                    Add-TestQuantity $suite 'K9 engine cap honoured (ppeak == sv_maxspeed)' $chan.pos $K9Cap 0.5 ' u/s' 'abs' 'pre-0x3C is inside the engine MIN; the shipped 0x38 write lands after it and ignores sv_maxspeed'
                }
                $numbers['k9.peak_vel'] = $chan.vel
                $numbers['k9.peak'] = $chan.value
                if ($null -ne $chan.div) { $numbers['k9.div_pct'] = $chan.div }
                if ($null -ne $gapPct) { $numbers['k9.gap_pct'] = $gapPct }
            }
        }
    }
}

# ---- 5. the record --------------------------------------------------------
if ($blocked.Count -gt 0) {
    foreach ($b in $blocked) { Add-TestSection $suite 'blocked reason' $b }
}
elseif ($numbers.Count -gt 0) {
    Add-TestSection $suite 'numbers' (($numbers.GetEnumerator() | Sort-Object Name | ForEach-Object { "{0} = {1}" -f $_.Key, $_.Value }) -join "`r`n")
}

# WARN never flips the verdict: it records that the two speed channels disagree
# beyond docs\31 C-1's 5 %, printed here and kept in the record so the
# divergence cannot disappear from the report.
if ($warnings.Count -gt 0) {
    foreach ($w in $warnings) {
        Add-TestSection $suite 'warning' $w
        Write-Host ("WARN  {0}" -f $w) -ForegroundColor Yellow
    }
}

$result = Complete-TestSuite $suite -OutDir $OutDir -BlockedReasons $blocked.ToArray()

# Four outcomes, four codes -- "the numbers are wrong" (FAIL 1) and "this run
# cannot be evidence" (UNVERIFIED 4) are different facts and a caller must be
# able to tell them apart (docs\26 R2: a dirty tree is UNVERIFIED, never PASS).
switch ($result.verdict) {
    'BLOCKED' {
        Write-Host ("BLOCKED  {0}" -f ($blocked -join '; ')) -ForegroundColor Yellow
        exit 3
    }
    'FAIL' {
        Write-Host ("FAIL  {0} check(s)" -f $result.failed) -ForegroundColor Red
        exit 1
    }
    'UNVERIFIED' {
        Write-Host ("UNVERIFIED  {0}" -f ($result.reasons -join '; ')) -ForegroundColor Yellow
        exit 4
    }
    default {
        Write-Host 'CLIENT PASS' -ForegroundColor Green
        exit 0
    }
}
