# tests/local_host_suite.ps1 -- the CLIENT-HOSTED (listen) half of the bench.
#
# WHY THIS EXISTS (docs\73 stage 6)
#   Every other suite here drives a dedicated server over RCON.  The whole point of
#   docs\73 is that the same three smx also have to work on the owner's own client
#   (`left4dead2.exe -insecure`, local listen server, no cs2u_launch), and nothing in
#   tests\ could say whether they still do -- the four stages were verified by hand.
#   This suite is the machine-checkable version of that: it drives the in-game console
#   with scancodes, reads `left4dead2\cs16_trace.log` plus the SM log, and judges the
#   four things docs\73 promised (site resolves / D6 impulse / D4 two pop tiers / D5 edge).
#
# WHAT IT NEEDS
#   * the client running, in a map, ON THE LOCAL SERVER, with the three smx loaded;
#   * the in-game console OPEN (the game reads raw input; see docs\21 -- `Send-Keys`
#     uses tests\_client_type.ps1, which types into the console that is already open).
#     Pass -OpenConsole if it is closed and you want this script to toggle it once.
#   * cs1.6 model active for the target client (the pop/edge paths are gated on it).
#
# EXIT
#   0 PASS      1 FAIL      3 BLOCKED (no client / input did not reach / plugin absent)
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

param(
    # Client index the commands are aimed at (the host is 1 on a listen server).
    [int]$Client = 1,
    # Toggle the console once before typing (default: it is already open).
    [switch]$OpenConsole,
    # Tolerances, in units.  docs\73's own bands.
    [double]$PopTier0 = 18.0,
    [double]$PopTier0Tol = 1.0,
    [double]$PopTier1 = 35.2,
    [double]$PopTier1Tol = 2.0,
    [double]$ImpulseTol = 0.01,
    # Segments the D5 chain has to reach (docs\73 D5: >= 3).
    [int]$ChainMin = 3,
    # How long one command is given to show up in the trace.
    [int]$SettleMs = 2500
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$GameDir     = Split-Path -Parent $ProjectRoot
$ClientDir   = Join-Path $GameDir 'Left 4 Dead 2'
$TracePath   = Join-Path $ClientDir 'left4dead2\cs16_trace.log'
$LogsDir     = Join-Path $ClientDir 'left4dead2\addons\sourcemod\logs'
$TypeScript  = Join-Path $PSScriptRoot '_client_type.ps1'

. (Join-Path $PSScriptRoot 'lib\ds_harness.ps1')

$suite = New-TestSuite -Name 'local_host' -Title 'client-hosted (listen) parity -- docs\73'
$blocked = @()

function Get-TraceTail {
    param([int]$Lines = 400)
    if (-not (Test-Path $TracePath)) { return @() }
    return @(Get-Content -Tail $Lines -Encoding UTF8 $TracePath)
}

function Get-MainLogTail {
    param([int]$Lines = 600)
    $today = Join-Path $LogsDir ('L{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    if (-not (Test-Path $today)) { return @() }
    return @(Get-Content -Tail $Lines -Encoding UTF8 $today)
}

# Send one console line.  Returns $true when the trace grew, which is the only
# receipt this bench has: the game either acted on the line or it did not.
function Send-LocalCmd {
    param([string]$Text)
    $before = (Get-TraceTail -Lines 1).Count
    $beforeStamp = if (Test-Path $TracePath) { (Get-Item $TracePath).LastWriteTimeUtc } else { [datetime]::MinValue }
    $callArgs = @{ Text = $Text; CharDelayMs = 20 }
    if ($OpenConsole) { $callArgs['OpenConsole'] = $true }
    $null = & $TypeScript @callArgs
    Start-Sleep -Milliseconds $SettleMs
    $afterStamp = if (Test-Path $TracePath) { (Get-Item $TracePath).LastWriteTimeUtc } else { [datetime]::MinValue }
    return ($afterStamp -gt $beforeStamp)
}

# Pull the LAST line matching $Pattern and return the given capture group as a double.
# $Matches cannot be read by the caller (any further -match clobbers it), so the group is
# read here and returned as a value -- that bug made the first run report 0 for every
# measurement while the log clearly had the numbers (2026-12-12 23:11).
function Get-LastValue {
    param([string[]]$Lines, [string]$Pattern, [int]$Group = 1)
    if (-not $Lines) { return [double]::NaN }
    $hit = $Lines | Where-Object { $_ -match $Pattern } | Select-Object -Last 1
    if ($null -eq $hit) { return [double]::NaN }
    $m = [regex]::Match($hit, $Pattern)
    if (-not $m.Success -or $m.Groups.Count -le $Group) { return [double]::NaN }
    return [double]$m.Groups[$Group].Value
}

function Get-Latest {
    param([string[]]$Lines, [string]$Pattern)
    $hit = $Lines | Where-Object { $_ -match $Pattern } | Select-Object -Last 1
    return $hit
}

try {
    # ---- preconditions -----------------------------------------------------
    $proc = Get-Process left4dead2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc) {
        $blocked += 'left4dead2 is not running'
    }
    else {
        Add-TestMeta $suite 'client_pid' "$($proc.Id)"
    }

    $main = Get-MainLogTail
    # Judge the LAST of the two mutually exclusive lines, not "did this ever appear":
    # today's log carries every reload since the morning, and the first run of this
    # suite blocked on a "did not resolve" line from 22:02 that the fix had already
    # superseded (measured 2026-12-12 23:10).
    $lastSiteLine = $main | Where-Object { $_ -match 'jump_const: (jump function at|signature .* did not resolve)' } |
                    Select-Object -Last 1
    $hasSite    = ($null -ne $lastSiteLine) -and ($lastSiteLine -match 'jump function at')
    $siteFailed = ($null -ne $lastSiteLine) -and ($lastSiteLine -match 'did not resolve')
    $hasFallback = ($null -ne (Get-Latest $main 'listen host -- post detour NOT installed'))

    if (-not $hasFallback) {
        $blocked += 'the SM log has no "listen host -- post detour NOT installed" line: this is not a client-hosted run, or cs2movement is not loaded'
    }
    if ($siteFailed) {
        $blocked += 'the log still says the signature did not resolve: the gamedata Addresses entry is missing'
    }

    if ($blocked.Count -eq 0) {
        # ---- stage 1: the site resolves (docs\73 stage 1) -------------------
        Add-TestCheck $suite 'local: the jump-height site resolves on this build' $hasSite $lastSiteLine

        # ---- stage 2 / D6: the steady constant is the impulse's height -----
        $h = Get-LastValue $main 'jump_const: height ([0-9.]+) written for impulse' 1
        $v = Get-LastValue $main 'jump_const: height [0-9.]+ written for impulse ([0-9.]+)' 1
        if ([double]::IsNaN($h) -or [double]::IsNaN($v)) {
            $blocked += 'no "height <h> written for impulse <v>" line: the fallback never ran'
        }
        else {
            $want = ($v * $v) / 1600.0
            Add-TestQuantity $suite 'D6: the steady constant is v^2/1600' $h $want `
                ([math]::Round($want * $ImpulseTol, 3)) 'u'
        }
    }

    if ($blocked.Count -eq 0) {
        # ---- D4: both pop tiers, keyboard-free (docs\73 stage 4) -----------
        $null = Send-LocalCmd "cs16movement_fakeduck 1; cs16movement_duck_pop 1; cs16movement_duck_pop_h 18; cs16movement_duck_pop_mode 0; sm_cs16_fakeduck 3 $Client"
        $trace = Get-TraceTail
        $tier0 = Get-LastValue $trace 'POP-LAND client=\d+ .* apex=([0-9.]+)'
        if ([double]::IsNaN($tier0)) {
            $blocked += 'the mode-0 pop produced no POP-LAND line (is the client standing on the ground in cs1.6 model?)'
        }
        else {
            Add-TestQuantity $suite 'D4: pop tier 0 (displacement, 18 u)' $tier0 $PopTier0 $PopTier0Tol 'u'
        }

        $null = Send-LocalCmd "cs16movement_duck_pop_mode 1; sm_cs16_fakeduck 3 $Client"
        $trace = Get-TraceTail
        $tier1 = Get-LastValue $trace 'POP-LAND client=\d+ .* apex=([0-9.]+)'
        if ([double]::IsNaN($tier1)) {
            $blocked += 'the mode-1 pop produced no POP-LAND line'
        }
        else {
            Add-TestQuantity $suite 'D4: pop tier 1 (velocity, un-crouch compensated)' $tier1 $PopTier1 $PopTier1Tol 'u'
        }
    }

    if ($blocked.Count -eq 0) {
        # ---- D5: the landing edge, with a fake held key (stage 5) ----------
        $null = Send-LocalCmd "cs16movement_bhop_hold 1; cs16movement_fakejump 1; sm_cs16_fakejump 200 $Client"
        Start-Sleep -Milliseconds 1200
        $trace = Get-TraceTail -Lines 800
        $arms = @($trace | Where-Object { $_ -match 'BHOP-ARM client=' }).Count
        $takeoffs = @($trace | Where-Object { $_ -match 'TAKEOFF client=' }).Count
        $segments = [math]::Min($arms, $takeoffs)
        Add-TestQuantity $suite 'D5: the landing edge chains at least N segments' $segments $ChainMin 0 'segments' 'ge' $("arms=$arms takeoffs=$takeoffs")
        $null = Send-LocalCmd "cs16movement_bhop_hold 0; cs16movement_fakejump 0"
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
    $outDir = Join-Path (Join-Path $ProjectRoot 'tests\results') "local-host-$stamp"
    $res = Complete-TestSuite -Suite $suite -OutDir $outDir -BlockedReasons $blocked
    Write-Host "report -> $outDir"
    if ($blocked.Count -gt 0) { exit 3 }
    if (-not $res.ok) { exit 1 }
    exit 0
}
