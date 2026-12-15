# tests/_cs16_k8_edge.ps1 -- K8: measure the realised edge-friction multiplier.
#
# WHY THIS EXISTS
#   docs\05 12.4 left K8 (the "multiplier cross-check, 2.0 +- 0.30") UNVERIFIED
#   with the note "needs a CS 1.6 reference client with amx_phys".  That is true
#   for a *cross-engine* comparison, but not for the question the item is really
#   asking: does the multiplier the cvar names actually reach the arithmetic?
#
#   Since 1.0.26 the plugin logs one FTICK line per tick while a forcewish window
#   is armed, carrying the speed and the edge multiplier that acted on it.  With
#   those two numbers the realised multiplier can be *solved*:
#
#     one ground tick is  friction  ->  accelerate   (cs16movement_physics.sp)
#     friction : drop   = max(speed, stopspeed) * friction_cvar * mult * dt
#     accel    : elspeed= accel_cvar * dt * wishspeed, capped by (wishspeed-speed)
#
#   When the accel cap binds, the added speed is exactly accel*dt*wishspeed and
#   the drop is (cap - dV).  Dividing by the mult=1 drop gives the multiplier
#   that was really applied -- no model of the *engine*, only of these 20 lines
#   of ours, and the flat ticks (mult 1) act as the control that proves the
#   arithmetic (they must come out at 1.00 +- 0.15).
#
# WHY FORCEWISH AND NOT THE KEYBOARD
#   A ledge is a few ticks wide; keyboard input lands on random ticks.  forcewish
#   drives the exact same move path with the wish held constant, tick by tick.
#
# USAGE
#   powershell -File tests\_cs16_k8_edge.ps1                 # sweep 8 directions, then measure
#   powershell -File tests\_cs16_k8_edge.ps1 -Degrees 90,45  # try only these headings
#   powershell -File tests\_cs16_k8_edge.ps1 -RunTicks 400
#
#   Needs a server with at least one client in game (the probe drives that body).
#   The map must have a ledge reachable on foot from where the client stands; the
#   sweep finds the heading, and a run that finds none is BLOCKED, not a number.
#
# OUTPUT
#   tests\results\cs16-k8-<stamp>\k8.md + k8.json (measure.v2).
#   Exit: 0 PASS / 1 FAIL / 3 BLOCKED / 4 UNVERIFIED.
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

param(
    [string]$DsDir = $env:CS2U_DS_DIR,
    [string]$DsHost = $env:CS2U_DS_HOST,
    [int]$Port = 27016,
    [int]$Client = 1,
    [int]$Uid = 0,

    # Sweep headings (degrees, 0 = +X) and how long each probe runs.
    [int[]]$Degrees = @(0, 45, 90, 135, 180, 225, 270, 315),
    [int]$SweepTicks = 160,
    [int]$RunTicks = 300,

    # docs\05 12.4: the CS 1.6 reference value and its tolerance.
    [double]$Expected = 2.0,
    [double]$Tolerance = 0.30,
    [double]$ControlTolerance = 0.15,

    [switch]$SkipGate,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$env:CS2U_DS_DIR = $DsDir
$env:CS2U_DS_HOST = $DsHost
$env:CS2U_DS_PORT = "$Port"
. (Join-Path $PSScriptRoot 'lib\ds_harness.ps1')

$expectedVersion = Get-Cs2uVersion
Update-DsHostFromLog

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
if (-not $OutDir) { $OutDir = Join-Path $PSScriptRoot "results\cs16-k8-$stamp" }

$suite = New-TestSuite -Name 'cs16-k8' -Title 'CS 1.6 edge friction - realised multiplier (K8)'
Add-TestMeta $suite 'ds' $DsDir
Add-TestMeta $suite 'sweep_ticks' "$SweepTicks"
Add-TestMeta $suite 'run_ticks' "$RunTicks"

$blocked = New-Object System.Collections.Generic.List[string]
$traceLog = Join-Path (Get-DsRoot) 'left4dead2\cs16_trace.log'

function Read-Since([long]$off) {
    if (-not (Test-Path $traceLog)) { return '' }
    $fs = [IO.File]::Open($traceLog, 'Open', 'Read', 'ReadWrite')
    try {
        if ($fs.Length -le $off) { return '' }
        $fs.Position = $off
        $sr = New-Object IO.StreamReader($fs)
        return $sr.ReadToEnd()
    } finally { $fs.Dispose() }
}

function Mark {
    if (-not (Test-Path $traceLog)) { return 0 }
    return (Get-Item $traceLog).Length
}

# FTICK lines are the 1.0.26 per-tick trace (forcewish window + debug 1).
function Get-FTicks([string]$Text) {
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches($Text, 'FTICK client=\d+ n=(\d+) speed=([\d.]+) edge=([\d.]+) ground=(\d) target=([\d.]+)')) {
        $rows.Add([pscustomobject]@{
            n      = [int]$m.Groups[1].Value
            speed  = [double]$m.Groups[2].Value
            edge   = [double]$m.Groups[3].Value
            ground = [int]$m.Groups[4].Value
            target = [double]$m.Groups[5].Value
        })
    }
    return $rows
}

function Get-CvarValue([string]$Name) {
    $r = Invoke-Rcon @("sm_cvar $Name")
    if ($r -match ('"' + [regex]::Escape($Name) + '":\s*"(-?[\d.]+)"')) { return [double]$Matches[1] }
    if ($r -match '(-?[\d.]+)') { return [double]$Matches[1] }
    return [double]::NaN
}

function Get-StatsText { return (Invoke-Rcon @('sm_cs16_stats')) }

function Get-StatRow([string]$Tag) {
    $pat = if ($Tag) { '\[CS16\] ' + $Tag + ' client=' + $Client + '\b' } else { '\[CS16\] client=' + $Client + '\b' }
    foreach ($l in ((Get-StatsText) -split "`r?`n")) { if ($l -match $pat) { return $l.Trim() } }
    return ''
}

# ---- 1. the bench ----------------------------------------------------------
$status = Invoke-Rcon @('status')
$rconOk = $status -match 'players :'
Add-TestSection $suite 'status' $status
Add-TestCheck $suite 'server answers RCON' $rconOk ''
$map = ''
if ($status -match 'map\s+:\s+(\S+)') { $map = $Matches[1] }
$tick = 0
$log = Get-DsConsoleLog
if (Test-Path $log) {
    # Whole file, not a tail window: the boot line scrolls out of any fixed tail
    # once the map has loaded (measured 2026-12-08: a 4000-line tail had lost it).
    $m = Select-String -Path $log -Pattern 'tickrate:\s*(\d+)' | Select-Object -Last 1
    if ($m) { $tick = [int]$m.Matches[0].Groups[1].Value }
    else {
        $m2 = Select-String -Path $log -Pattern 'interval=([\d.]+)' | Select-Object -Last 1
        if ($m2) {
            $iv = [double]$m2.Matches[0].Groups[1].Value
            if ($iv -gt 0) { $tick = [int][math]::Round(1.0 / $iv) }
        }
    }
}
$script:Cs2uRunMap = $map
$script:Cs2uRunTick = $tick
Add-TestMeta $suite 'map' $map
Add-TestMeta $suite 'tick' "$tick"

if (-not $rconOk) { $blocked.Add('bed-unreachable: RCON did not answer `status`') }
elseif ($tick -le 0) { $blocked.Add('bed-tick-unknown: console.log has no "tickrate:" line') }

if ($rconOk) {
    $pluginStatus = Invoke-Rcon @('sm_cs2u_status')
    $verOk = $pluginStatus -match ('== CS2Unified {0} ==' -f [regex]::Escape($expectedVersion))
    Add-TestCheck $suite ("plugin reports {0}" -f $expectedVersion) $verOk ''
    if (-not $verOk) { $blocked.Add(("plugin-version-mismatch: server does not report {0}" -f $expectedVersion)) }

    if ($Uid -le 0 -and $status -match '(?m)^#\s+(\d+)\s+\d+\s+"') { $Uid = [int]$Matches[1] }
    Add-TestCheck $suite 'a client is connected (the probe drives its body)' ($Uid -gt 0) "uid=$Uid"
    if ($Uid -le 0) { $blocked.Add('client-absent: forcewish needs a body to drive') }
}

# ---- 2. the gate + the constants the arithmetic needs ----------------------
$friction = [double]::NaN; $stopspeed = [double]::NaN; $accel = [double]::NaN
$edgeCvarValue = [double]::NaN
if ($blocked.Count -eq 0) {
    if (-not $SkipGate) {
        $null = Invoke-Rcon @('sm_cvar cs16movement_enable 1')
        $null = Invoke-Rcon @('sm_cvar cs16movement_debug 1')
        $null = Invoke-Rcon @("sm_cs2u_model cs16 #$Uid")
    }
    $row = ''
    for ($i = 0; $i -lt 12; $i++) {
        $row = Get-StatRow ''
        if ($row -match 'model=2') { break }
        Start-Sleep -Milliseconds 500
    }
    $who = Get-StatRow 'who'
    Add-TestSection $suite 'stats before the run' ((Get-StatsText))
    Add-TestCheck $suite 'model switch took (model=2)' ($row -match 'model=2') $row
    Add-TestCheck $suite 'the module reports it is driving (active=1)' ($who -match 'active=1') $who
    if ($row -notmatch 'model=2' -or $who -notmatch 'active=1') {
        $blocked.Add('model-not-active: sm_cs2u_model cs16 did not take')
    }

    $friction = Get-CvarValue 'cs16movement_friction'
    $stopspeed = Get-CvarValue 'cs16movement_stopspeed'
    $accel = Get-CvarValue 'cs16movement_accelerate'
    $edgeCvarValue = Get-CvarValue 'cs16movement_edgefriction'
    Add-TestMeta $suite 'cvars' ("friction={0} stopspeed={1} accel={2} edgefriction={3}" -f $friction, $stopspeed, $accel, $edgeCvarValue)
    if ([double]::IsNaN($friction) -or [double]::IsNaN($stopspeed) -or [double]::IsNaN($accel)) {
        $blocked.Add('cvar-unreadable: could not read cs16movement_friction/stopspeed/accel, so the drop cannot be normalised')
    }
}

$dt = if ($tick -gt 0) { 1.0 / $tick } else { 0.0 }

# Anchor the run where the client stands now: every sweep heading must start from
# the same spot, and the first forcewish would otherwise move the start point for
# the headings that follow.
if ($blocked.Count -eq 0) {
    $null = Invoke-Rcon @("sm_cs16_anchor #$Uid")
    Start-Sleep -Milliseconds 400
    $anchorRow = Get-StatRow 'anchor'
    Add-TestMeta $suite 'anchor' $anchorRow
    Add-TestCheck $suite 'an anchor is recorded for the sweep' ($anchorRow -match 'pos=') $anchorRow
    if ($anchorRow -notmatch 'pos=') { $blocked.Add('no-anchor: sm_cs16_anchor did not record the client position') }
}

# One probed heading: reset to the anchor, drive SweepTicks, count edge ticks.
function Invoke-Probe {
    param([double]$Degrees, [int]$Ticks)

    $rad = $Degrees * [math]::PI / 180.0
    $dx = [math]::Round([math]::Cos($rad), 3)
    $dy = [math]::Round([math]::Sin($rad), 3)
    $null = Invoke-Rcon @("sm_cs16_reset #$Uid")
    Start-Sleep -Milliseconds 400
    $null = Invoke-Rcon @('sm_cs16_stats reset')
    Start-Sleep -Milliseconds 200
    $mark = Mark
    $fw = Invoke-Rcon @("sm_cs16_forcewish $dx $dy $Ticks #$Uid")
    # 64 tick: Ticks/64 s, plus slack for the RCON round trip and the log flush.
    Start-Sleep -Milliseconds ([int]($Ticks / [double][math]::Max($tick, 1) * 1000) + 900)
    $text = Read-Since $mark
    $ft = Get-FTicks $text
    $ground = @($ft | Where-Object { $_.ground -eq 1 })
    $edge = @($ground | Where-Object { $_.edge -gt 1.0 })
    return [pscustomobject]@{
        degrees = $Degrees; dir = "$dx,$dy"; ticks = $ft.Count
        ground = $ground.Count; edge = $edge.Count
        forcewish = (($fw -split "`n") | Select-Object -First 2) -join ' '; text = $text
    }
}

# The realised multiplier: one ground tick = friction(mult) then accelerate.
#   drop = cap - dV   (only when the accel cap binds, proved per tick)
#   unit = max(speed, stopspeed) * friction * dt   (the mult=1 drop)
function Measure-Multiplier {
    param($Ft, [double]$Target)

    $units = New-Object System.Collections.Generic.List[object]
    $cap = $accel * $dt * $Target
    for ($i = 1; $i -lt $Ft.Count; $i++) {
        $a = $Ft[$i - 1]; $b = $Ft[$i]
        if ($a.ground -ne 1 -or $b.ground -ne 1) { continue }
        if ($b.n -ne ($a.n + 1)) { continue }
        $dv = $b.speed - $a.speed
        $drop = $cap - $dv
        # The cap binds only if (target - (speed after friction)) >= cap, with a
        # margin.  Without the margin the test is circular: on a tick where the
        # speed is pinned at the target the cap does NOT bind, yet the assumed
        # drop makes the inequality sit exactly on equality and the tick is
        # admitted -- that is how a mult=1 run first solved to 1.25.
        $afterFriction = $a.speed - $drop
        if (($Target - $afterFriction) -lt ($cap + 2.0)) { continue }
        $base = [math]::Max($a.speed, $stopspeed) * $friction * $dt
        if ($base -le 0.01) { continue }
        $units.Add([pscustomobject]@{
            n = $a.n; speed = $a.speed; dv = [math]::Round($dv, 2)
            edge = $a.edge; drop = [math]::Round($drop, 2)
            mult = [math]::Round($drop / $base, 3)
        })
    }
    return $units
}

function Get-Median($Values) {
    $v = @($Values | Sort-Object)
    if ($v.Count -eq 0) { return [double]::NaN }
    $mid = [int][math]::Floor($v.Count / 2)
    if ($v.Count % 2) { return $v[$mid] }
    return [math]::Round(($v[$mid - 1] + $v[$mid]) / 2.0, 3)
}

# ---- 3. find a ledge ------------------------------------------------------
$best = $null
$sweepRows = New-Object System.Collections.Generic.List[object]
if ($blocked.Count -eq 0) {
    foreach ($deg in $Degrees) {
        $p = Invoke-Probe $deg $SweepTicks
        $sweepRows.Add($p)
        Write-Host ("  sweep {0,5} deg  ticks={1,3} ground={2,3} edge={3,3}" -f $p.degrees, $p.ticks, $p.ground, $p.edge)
        if ($null -eq $best -or $p.edge -gt $best.edge) { $best = $p }
    }
    Add-TestSection $suite 'direction sweep' (($sweepRows | ForEach-Object {
        "deg={0,5} dir={1} ftick={2} ground={3} edge={4}" -f $_.degrees, $_.dir, $_.ticks, $_.ground, $_.edge
    }) -join "`r`n")
    Add-TestMeta $suite 'ledge_heading' ("{0} deg ({1})" -f $best.degrees, $best.dir)
    Add-TestQuantity $suite 'ledge found: edge ticks in the best heading' ([double]$best.edge) 3 0 ' ticks' 'ge' ''
    if ($best.edge -lt 3) {
        $blocked.Add(("no-ledge: the best of {0} headings produced {1} edge tick(s) in {2} ticks -- the client is not standing near a ledge, move it and re-run" -f $Degrees.Count, $best.edge, $SweepTicks))
    }
}

# ---- 4. measure -----------------------------------------------------------
# Two runs over the SAME path:
#   A  the multiplier as configured (the cvar under test)
#   B  the multiplier forced to 1.0 -- the control.  Same geometry, same speeds,
#      same estimator, so any bias in the accel/friction model cancels in A/B.
# The first measurement on the plank showed why the control cannot come from the
# same window: a narrow plank makes EVERY ground tick an edge tick (measured
# 120/120), so there were no mult=1 ticks to compare against.
if ($blocked.Count -eq 0) {
    try {
        $runA = Invoke-Probe $best.degrees $RunTicks
        $ftA = Get-FTicks $runA.text
        Add-TestSection $suite 'run A (edge friction as configured), raw FTICK' (($runA.text -split "`r?`n" | Select-Object -First 40) -join "`r`n")
        Add-TestQuantity $suite 'window A: FTICK ticks sampled' ([double]$ftA.Count) ([double]$RunTicks) 16 ' ticks' 'abs' ''
        $target = if ($ftA.Count) { ($ftA | Select-Object -First 1).target } else { 0.0 }
        $uA = Measure-Multiplier $ftA $target
        $edgeA = @($uA | Where-Object { $_.edge -gt 1.0 })

        $null = Invoke-Rcon @('sm_cvar cs16movement_edgefriction 1')
        Start-Sleep -Milliseconds 400
        $runB = Invoke-Probe $best.degrees $RunTicks
        $ftB = Get-FTicks $runB.text
        Add-TestSection $suite 'run B (edge friction forced off), raw FTICK' (($runB.text -split "`r?`n" | Select-Object -First 40) -join "`r`n")
        $uB = Measure-Multiplier $ftB $target
    } finally {
        if (-not [double]::IsNaN($edgeCvarValue)) {
            $null = Invoke-Rcon @(("sm_cvar cs16movement_edgefriction {0}" -f $edgeCvarValue))
        }
    }

    Add-TestSection $suite 'run A per-tick solves' (($uA | Select-Object -First 40 | ForEach-Object {
        "n={0} speed={1} dv={2} edge={3} drop={4} mult={5}" -f $_.n, $_.speed, $_.dv, $_.edge, $_.drop, $_.mult
    }) -join "`r`n")
    Add-TestSection $suite 'run B per-tick solves' (($uB | Select-Object -First 40 | ForEach-Object {
        "n={0} speed={1} dv={2} edge={3} drop={4} mult={5}" -f $_.n, $_.speed, $_.dv, $_.edge, $_.drop, $_.mult
    }) -join "`r`n")

    Add-TestQuantity $suite 'edge ticks solved in run A (cap binding)' ([double]$edgeA.Count) 3 0 ' ticks' 'ge' ''
    Add-TestQuantity $suite 'control ticks solved in run B (cap binding)' ([double]$uB.Count) 3 0 ' ticks' 'ge' ''

    $edgeMult = Get-Median ($edgeA | ForEach-Object { $_.mult })
    $controlMult = Get-Median ($uB | ForEach-Object { $_.mult })
    $rng = $null
    if ($edgeA.Count) { $rng = ($edgeA | Measure-Object -Property speed -Minimum -Maximum) }

    Add-TestQuantity $suite 'K8 control: multiplier solved with the cvar at 1.0' $controlMult 1.0 $ControlTolerance 'x' 'abs' 'the estimator itself must return 1.0 on a run where the cvar says 1.0'
    Add-TestQuantity $suite 'K8 realised edge multiplier (run A)' $edgeMult $Expected $Tolerance 'x' 'abs' ("docs\05 12.4 reference {0} +- {1}; speeds {2}..{3}" -f $Expected, $Tolerance, $(if ($rng) { [math]::Round($rng.Minimum, 1) } else { 0 }), $(if ($rng) { [math]::Round($rng.Maximum, 1) } else { 0 }))

    # The ratio is the bias-free form: both runs share geometry and estimator.
    $ratio = if ($controlMult -gt 0.01) { [math]::Round($edgeMult / $controlMult, 3) } else { [double]::NaN }
    Add-TestQuantity $suite 'K8 ratio: run A / run B' $ratio $Expected $Tolerance 'x' 'abs' 'same path, multiplier on vs off'
}

# ---- 5. record ------------------------------------------------------------
if ($blocked.Count -gt 0) {
    foreach ($b in $blocked) { Add-TestSection $suite 'blocked reason' $b }
}

$result = Complete-TestSuite $suite -OutDir $OutDir -BlockedReasons $blocked.ToArray()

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
        Write-Host 'K8 PASS' -ForegroundColor Green
        exit 0
    }
}
