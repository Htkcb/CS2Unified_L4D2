# tests/local_host_bhop_human.ps1 -- the one measurement the bench cannot fake.
#
# WHY THIS EXISTS (docs\73 stage 5, the UNVERIFIED half)
#   Stage 5 proved the landing edge with a FAKE held key: the server can inject IN_JUMP,
#   so a chain forms without a keyboard.  It cannot inject MOVE (docs\66 §5.4.4: eight
#   ticks of IN_FORWARD moved the player 0.00 units, because a survivor's displacement
#   comes from NextBot/AI paths, not from usercmd buttons).  So "hold space and run"
#   -- the actual technique -- has to be a human round, and this script is the machine
#   half of it: it arms the switches, prints the hand-order where the player can see it,
#   watches the trace for a window, and judges what came out.
#
# WHAT IT JUDGES (and what it refuses to judge)
#   * segments        TAKEOFF lines inside the window (chain length; floor)
#   * arm delivery    every BHOP-ARM should become a TAKEOFF, not a BHOP-CANCEL
#   * landing speed   POP-LAND speed= is the horizontal speed at each landing; a chain
#                     that keeps its ground speed stays high, one that loses it decays
#   * decay           last landing vs first, with a tolerance
#   It does NOT judge "feel".  docs\26 §7 keeps that out of the machine on purpose.
#
# EXIT
#   0 PASS   1 FAIL   3 BLOCKED (no client / no TAKEOFF at all = input never reached)
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

param(
    [int]$Client = 1,
    # How long the player has to run the chain.
    [int]$WindowSec = 30,
    # The chain must reach this many segments (docs\73 D5 says >= 3).
    [int]$MinSegments = 3,
    # Horizontal speed at each landing must hold at or above this (u/s).  The cs1.6
    # model's target is 250; 200 is "the chain did not lose its ground speed".
    [double]$MinLandSpeed = 200.0,
    # How much the last landing may sit below the first (u/s).
    [double]$MaxLandDecay = 10.0,
    # Toggle the in-game console once before typing (default: it is already open).
    [switch]$OpenConsole,
    # Do not arm/disarm the switches (the player set them by hand).
    [switch]$NoArm
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$GameDir     = Split-Path -Parent $ProjectRoot
$ClientDir   = Join-Path $GameDir 'Left 4 Dead 2'
$TracePath   = Join-Path $ClientDir 'left4dead2\cs16_trace.log'
$LogsDir     = Join-Path $ClientDir 'left4dead2\addons\sourcemod\logs'
$TypeScript  = Join-Path $PSScriptRoot '_client_type.ps1'

. (Join-Path $PSScriptRoot 'lib\ds_harness.ps1')

$suite = New-TestSuite -Name 'local_host_bhop' -Title 'human bhop chain on a client-hosted server -- docs\73 D5'
$blocked = @()

function Send-LocalCmd {
    param([string]$Text)
    $callArgs = @{ Text = $Text; CharDelayMs = 20 }
    if ($OpenConsole) { $callArgs['OpenConsole'] = $true }
    $null = & $TypeScript @callArgs
    Start-Sleep -Milliseconds 600
}

function Get-TraceLines {
    if (-not (Test-Path $TracePath)) { return @() }
    return @(Get-Content -Encoding UTF8 $TracePath)
}

function Get-MainLogTail {
    $today = Join-Path $LogsDir ('L{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    if (-not (Test-Path $today)) { return @() }
    return @(Get-Content -Tail 600 -Encoding UTF8 $today)
}

try {
    $proc = Get-Process left4dead2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc) { $blocked += 'left4dead2 is not running' }
    else { Add-TestMeta $suite 'client_pid' "$($proc.Id)" }

    $main = Get-MainLogTail
    $lastSite = $main | Where-Object { $_ -match 'jump_const: (jump function at|signature .* did not resolve)' } |
                Select-Object -Last 1
    if ($null -eq ($main | Where-Object { $_ -match 'listen host -- post detour NOT installed' } | Select-Object -Last 1)) {
        $blocked += 'the SM log has no "listen host -- post detour NOT installed" line: not a client-hosted run'
    }
    if ($lastSite -and ($lastSite -match 'did not resolve')) {
        $blocked += 'the jump-height site does not resolve (gamedata Addresses entry missing)'
    }

    if ($blocked.Count -eq 0) {
        # ---- arm ------------------------------------------------------------
        if (-not $NoArm) {
            # duck_pop off so the landing cannot be stolen by a pop (docs\71: an explicit
            # jump hold outranks the pop, but a stray duck press would arm it first).
            Send-LocalCmd "cs16movement_duck_pop 0; cs16movement_duck_pop_hold 0; cs16movement_duck_pop_auto 0; cs16movement_fakejump 0"
            Send-LocalCmd "cs16movement_bhop_hold 1; cs16movement_bhop_auto 0"
        }
        Add-TestMeta $suite 'window_sec' "$WindowSec"
        Add-TestMeta $suite 'min_segments' "$MinSegments"

        # The hand-order goes INTO the game console too: the player is looking at the
        # game, not at this terminal (docs\66 §5.7 -- the order is part of the method).
        Send-LocalCmd "echo === CS2U: hold SPACE + W, run, tap A/D in the air -- $WindowSec s ==="

        $beforeLines = (Get-TraceLines).Count
        Write-Host ''
        Write-Host ("  >>> run the chain for {0} s: hold SPACE, hold W, in the air tap A/D <<<" -f $WindowSec) -ForegroundColor Yellow
        Write-Host ''

        # Poll so the run can end early once enough segments have arrived.
        $deadline = (Get-Date).AddSeconds($WindowSec)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
            $new = @(Get-TraceLines | Select-Object -Skip $beforeLines)
            $takeoffs = @($new | Where-Object { $_ -match 'TAKEOFF client=' }).Count
            if ($takeoffs -ge ($MinSegments * 3)) { break }
        }

        $new = @(Get-TraceLines | Select-Object -Skip $beforeLines)
        $takeoffs = @($new | Where-Object { $_ -match 'TAKEOFF client=' })
        $arms     = @($new | Where-Object { $_ -match 'BHOP-ARM client=' })
        $cancels  = @($new | Where-Object { $_ -match 'BHOP-CANCEL client=' })
        $lands    = @($new | Where-Object { $_ -match 'POP-LAND client=' })
        # Horizontal speed per segment: BHOP-ARM's spd= is the number that exists on the
        # bhop path (POP-LAND only fires for a duck pop).  Measured 2026-12-12 23:18: the
        # first version of this script judged POP-LAND only and had to report BLOCKED on a
        # run that had nine perfectly good segments.
        $speeds   = @()
        foreach ($l in $arms) {
            $m = [regex]::Match($l, 'spd=([-0-9.]+)')
            if ($m.Success) { $speeds += [double]$m.Groups[1].Value }
        }
        if ($speeds.Count -eq 0) {
            foreach ($l in $lands) {
                $m = [regex]::Match($l, 'speed=([-0-9.]+)')
                if ($m.Success) { $speeds += [double]$m.Groups[1].Value }
            }
        }

        Add-TestMeta $suite 'takeoffs' "$($takeoffs.Count)"
        Add-TestMeta $suite 'arms' "$($arms.Count)"
        Add-TestMeta $suite 'cancels' "$($cancels.Count)"
        if ($speeds.Count -gt 0) {
            Add-TestMeta $suite 'land_speeds' (($speeds | ForEach-Object { '{0:N1}' -f $_ }) -join ',')
        }

        if ($takeoffs.Count -eq 0) {
            # No jump at all is not a FAIL: the run never became a measurement
            # (docs\26 §5 -- the player may not have been in the map / console stole the keys).
            $blocked += "no TAKEOFF inside the $WindowSec s window: the input never reached the game (or nobody jumped)"
        }
        else {
            Add-TestQuantity $suite 'D5: the human chain reaches N segments' $takeoffs.Count $MinSegments 0 'segments' 'ge' `
                ("arms=$($arms.Count) cancels=$($cancels.Count)")

            # One arm, one takeoff: an arm that turns into a cancel is the failure the
            # owner hit on 2026-12-12 22:05 (BHOP-ARM then BHOP-CANCEL held=1).
            $delivered = $takeoffs.Count
            Add-TestQuantity $suite 'D5: every armed landing is delivered as a takeoff' $delivered $arms.Count 1 'takeoffs' 'ge' `
                ("arms=$($arms.Count)")

            if ($speeds.Count -ge 2) {
                $sorted = @($speeds | Sort-Object)
                $median = $sorted[[int][math]::Floor($sorted.Count / 2)]
                Add-TestQuantity $suite 'D5: the chain keeps its landing speed' $median $MinLandSpeed 0 'u/s' 'ge' `
                    ("median of $($speeds.Count) landings")

                $first = $speeds[0]
                $last  = $speeds[$speeds.Count - 1]
                Add-TestQuantity $suite 'D5: the chain does not decay from first landing to last' $last ($first - $MaxLandDecay) 0 'u/s' 'ge' `
                    ("first={0:N1} last={1:N1}" -f $first, $last)
            }
            else {
                $blocked += 'fewer than two POP-LAND lines: the landing speed sequence cannot be judged'
            }
        }

        if (-not $NoArm) { Send-LocalCmd 'cs16movement_bhop_hold 0' }
    }
}
catch {
    Add-TestCheck $suite 'suite ran to completion' $false $_.Exception.Message
}
finally {
    # Fingerprint facts from the client's own logs, or the record downgrades to
    # UNVERIFIED for a reason that has nothing to do with the measurement.
    $null = Set-HostEnvFacts -ClientDir $ClientDir -Suite $suite

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $outDir = Join-Path (Join-Path $ProjectRoot 'tests\results') "bhoph-$stamp"
    $res = Complete-TestSuite -Suite $suite -OutDir $outDir -BlockedReasons $blocked
    Write-Host "report -> $outDir"
    if ($blocked.Count -gt 0) { exit 3 }
    if (-not $res.ok) { exit 1 }
    exit 0
}
