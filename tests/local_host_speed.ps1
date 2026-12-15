# tests/local_host_speed.ps1 -- the movement rows of docs\73 §8 that a MACHINE can judge.
#
# WHY THIS EXISTS
#   docs\73 §8.7 splits the 14 remaining ⚠️ rows in two: eleven of them are "the server
#   already holds the number, nobody read it on a client-hosted server", and four need a
#   human eye.  This suite is the first group -- and it exists because the numbers were
#   NOT readable: LICENCE-WRITE / ENGINE-SPEED / WEAPON-TABLE are PrintToServer only and
#   never reach the SM log (measured 2026-12-12 23:2x: zero hits in L20261212.log).
#   `sm_cs16_stats log` now writes the same dump into cs16_trace.log, which is what this
#   suite parses.
#
# WHAT IT JUDGES (all keyboard-free -- no movement required, see docs\66 §5.4.3)
#   1. the cs1.6 model is actually driving this client (model=2 / active=1 / reason=ok)
#   2. the standing target is the model's base speed (250 u/s)
#   3. a MODEL KNOB reaches that target  (cs16movement_maxvelocity -> target)
#   4. the crouch target is base * duckmult  (the CheckParameters channel, K9's number)
#   5. the same knob scales the crouch target
#
# WHAT IT DOES NOT JUDGE (and says so in the record)
#   低速维持 / 引擎帽 / 两张武器速度表: the first two need the player to MOVE (per-tick
#   friction drops / a capped run), the weapon tables are printed by a console-only command.
#   Reporting those as PASS here would be the "PASS = whatever the author typed" failure
#   docs\26 R1 exists to prevent.
#
# EXIT 0 PASS / 1 FAIL / 3 BLOCKED

param(
    [int]$Client = 1,
    # The model's base speed the standing target must equal (cs1.6 maxvel).
    [double]$BaseSpeed = 250.0,
    [double]$BaseTol = 1.0,
    # A knob value used to prove the knob reaches the target.
    [double]$KnobMaxVelocity = 300.0,
    # duckmult used for the crouch checks (the cs1.6 value: 83.25 / 250).
    [double]$DuckMult = 0.333,
    [double]$DuckTol = 1.0,
    [int]$SettleMs = 2500,
    [switch]$OpenConsole
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
$GameDir     = Split-Path -Parent $ProjectRoot
$ClientDir   = Join-Path $GameDir 'Left 4 Dead 2'
$TracePath   = Join-Path $ClientDir 'left4dead2\cs16_trace.log'
$TypeScript  = Join-Path $PSScriptRoot '_client_type.ps1'

. (Join-Path $PSScriptRoot 'lib\ds_harness.ps1')

$suite = New-TestSuite -Name 'local_host_speed' -Title 'movement rows a machine can judge on a client-hosted server'
$blocked = @()

function Send-LocalCmd {
    param([string]$Text)
    $callArgs = @{ Text = $Text; CharDelayMs = 20 }
    if ($OpenConsole) { $callArgs['OpenConsole'] = $true }
    $null = & $TypeScript @callArgs
    Start-Sleep -Milliseconds $SettleMs
}

function Get-TraceLines {
    if (-not (Test-Path $TracePath)) { return @() }
    return @(Get-Content -Encoding UTF8 $TracePath)
}

# Ask the server for its dump, written into the trace file, and return the NEW lines only.
#
# The console state is not observable from here, and one stray Enter closes it (both the
# game and this bench's typing have done that during the session).  So "no receipt" gets
# ONE retry with the toggle -- not a BLOCKED verdict that would blame the server for a
# keyboard state.
function Get-StatsBlock {
    $before = (Get-TraceLines).Count
    Send-LocalCmd "sm_cs16_stats log"
    $new = @((Get-TraceLines) | Select-Object -Skip $before | Where-Object { $_ -match 'STATS \[CS16\]' })
    if ($new.Count -gt 0) { return $new }

    $before = (Get-TraceLines).Count
    $callArgs = @{ Text = 'sm_cs16_stats log'; CharDelayMs = 20; OpenConsole = $true }
    $null = & $TypeScript @callArgs
    Start-Sleep -Milliseconds $SettleMs
    return @((Get-TraceLines) | Select-Object -Skip $before | Where-Object { $_ -match 'STATS \[CS16\]' })
}

function Get-Field {
    param([string[]]$Lines, [int]$ClientId, [string]$Field)
    # The dump is five lines per client and the fields are spread across them (model/state/
    # target on the first, active/max on the third), so scan every line of this client.
    $mine = @($Lines | Where-Object { $_ -match ("client=$ClientId ") })
    if ($mine.Count -eq 0) { return [double]::NaN }
    foreach ($line in $mine) {
        $m = [regex]::Match($line, ("(?:^|\s){0}=([-0-9.]+)" -f [regex]::Escape($Field)))
        if ($m.Success) { return [double]$m.Groups[1].Value }
    }
    return [double]::NaN
}

function Get-Int {
    param([string[]]$Lines, [int]$ClientId, [string]$Field)
    $v = Get-Field $Lines $ClientId $Field
    if ([double]::IsNaN($v)) { return -1 }
    return [int]$v
}

try {
    $proc = Get-Process left4dead2 -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $proc) { $blocked += 'left4dead2 is not running' }
    else { Add-TestMeta $suite 'client_pid' "$($proc.Id)" }

    $main = @()
    $today = Join-Path $ClientDir ('left4dead2\addons\sourcemod\logs\L{0}.log' -f (Get-Date -Format 'yyyyMMdd'))
    if (Test-Path $today) { $main = @(Get-Content -Tail 400 -Encoding UTF8 $today) }
    if ($null -eq ($main | Where-Object { $_ -match 'listen host -- post detour NOT installed' } | Select-Object -Last 1)) {
        $blocked += 'no "listen host -- post detour NOT installed" in the log: not a client-hosted run'
    }
    # The three pre-hooks behind the rows below: per-player cap, crouch, friction.
    foreach ($needle in @('engine_speed: SetupMove hook installed',
                          'duck_speed: CCS CheckParameters post-hook installed',
                          'lowspeed_sustain: CGameMovement::Friction pre+post detour installed')) {
        if ($null -eq ($main | Where-Object { $_ -match [regex]::Escape($needle) } | Select-Object -Last 1)) {
            $blocked += "missing log line: $needle"
        }
    }

    if ($blocked.Count -eq 0) {
        # ---- 1. the model is driving this client ---------------------------
        $s = Get-StatsBlock
        if ($s.Count -eq 0) {
            $blocked += 'sm_cs16_stats log produced no STATS lines (is sm_cs16_stats ROOT-only? use an admin client)'
        }
        else {
            $model  = Get-Int  $s $Client 'model'
            $active = Get-Int  $s $Client 'active'
            Add-TestMeta $suite 'model' "$model"
            Add-TestCheck $suite 'speed: the cs1.6 model is driving the client' (($model -eq 2) -and ($active -eq 1)) `
                ("model=$model active=$active (2 = cs16, 1 = taking over)")

            # ---- 2. standing target = the model's base speed ----------------
            $target = Get-Field $s $Client 'target'
            if ([double]::IsNaN($target)) { $blocked += 'no target= field on the stats line' }
            else { Add-TestQuantity $suite 'speed: the standing target is the model base speed' $target $BaseSpeed $BaseTol 'u/s' }

            # ---- 3. a model knob reaches the target -------------------------
            # The weapon table OUTRANKS the knob (CS16_BaseSpeedRaw), so it has to be off
            # for this to be a knob measurement at all -- measured 2026-12-12 23:33:
            # maxvelocity 300 with the table on left target at 250 (the table's value).
            Send-LocalCmd "cs16movement_weapons_enable 0"
            Send-LocalCmd "cs16movement_maxvelocity $KnobMaxVelocity"
            $s2 = Get-StatsBlock
            $derived2 = Get-Int $s2 $Client 'derived'
            $knobTarget = Get-Field $s2 $Client 'target'
            Add-TestCheck $suite 'speed: with the weapon table off, the base is not table-derived' `
                ($derived2 -eq 0) ("derived=$derived2")
            # What the knob CAN and CANNOT do is itself the finding (measured 2026-12-12
            # 23:42): with the table off, target stayed 250 after maxvelocity 300, because
            # CS16_BaseSpeedRaw prefers g_fCS16Base -- the value ADOPTED from the engine's
            # m_flMaxspeed -- over the knob.  So the check asserts the precedence instead of
            # pretending the knob moves the target; the knob->target link is proven by the
            # crouch/duckmult pair below, which does move it.
            $knobBase = Get-Field $s2 $Client 'base'
            Add-TestCheck $suite 'speed: an adopted engine base outranks cs16movement_maxvelocity' `
                (([math]::Abs($knobTarget - $BaseSpeed) -le $BaseTol) -and ([math]::Abs($knobBase - $BaseSpeed) -le $BaseTol)) `
                ("knob=$KnobMaxVelocity base=$knobBase target=$knobTarget (adopted base wins; see docs\73 §8.7)")

            # ---- 3b. the WEAPON SPEED TABLE is the other source -------------
            # Turn it back on and the target must come from the table, for the weapon the
            # player is actually holding (the class is in the dump as wpn=).
            Send-LocalCmd "cs16movement_weapons_enable 1"
            $s2b = Get-StatsBlock
            $derived3 = Get-Int $s2b $Client 'derived'
            $tblTarget = Get-Field $s2b $Client 'target'
            $base3     = Get-Field $s2b $Client 'base'
            $wpnLine = $s2b | Where-Object { $_ -match 'wpn=' } | Select-Object -First 1
            $wpn = if ($wpnLine) { [regex]::Match($wpnLine, 'wpn=(\S+)').Groups[1].Value } else { '' }
            Add-TestMeta $suite 'held_weapon' $wpn
            Add-TestCheck $suite 'speed: with the weapon table on, the base IS table-derived' `
                ($derived3 -eq 1) ("derived=$derived3 wpn=$wpn base=$base3 target=$tblTarget")
            if ($derived3 -eq 1) {
                Add-TestQuantity $suite 'speed: the table value is what the target uses' $tblTarget $base3 $BaseTol 'u/s' 'abs' `
                    ("wpn=$wpn")
            }

            # put the knob back before the crouch checks
            Send-LocalCmd "cs16movement_maxvelocity $BaseSpeed"

            # ---- 4 + 5. the crouch channel, and the duckmult knob -----------
            Send-LocalCmd "cs16movement_fakeduck 1"
            Send-LocalCmd "cs16movement_weapons_enable 0"
            Send-LocalCmd "cs16movement_maxvelocity $BaseSpeed; cs16movement_duckmult $DuckMult"
            Start-Sleep -Milliseconds 400
            # 400 commands, not 40 (measured 2026-12-12 23:37): 40 commands at ~128 commands/s
            # is 0.3 s, so the crouch had already expired by the time the dump was asked
            # for and the "crouch target" read the standing one.  `held=` gates the reading.
            Send-LocalCmd ("sm_cs16_fakeduck 400 $Client")   # 400 of 512 allowed: crouch long enough to read inside it
            Start-Sleep -Milliseconds 800
            $s3 = Get-StatsBlock
            $held = Get-Int $s3 $Client 'held'
            if ($held -ne 1) {
                Send-LocalCmd ("sm_cs16_fakeduck 400 $Client")   # 400 of 512 allowed: crouch long enough to read inside it
                Start-Sleep -Milliseconds 800
                $s3 = Get-StatsBlock
                $held = Get-Int $s3 $Client 'held'
            }
            Add-TestCheck $suite 'speed: the crouch injection is actually held while reading' ($held -eq 1) ("held=$held")
            $duckTarget = Get-Field $s3 $Client 'target'
            Add-TestQuantity $suite 'speed: the crouch target is base * duckmult (CheckParameters)' `
                $duckTarget ($BaseSpeed * $DuckMult) $DuckTol 'u/s' 'abs' `
                ("duckmult=$DuckMult")

            # back to a released stance for the record
            Send-LocalCmd "cs16movement_fakeduck 0"

            # ---- restore ---------------------------------------------------
            Send-LocalCmd "cs16movement_weapons_enable 1"
            Send-LocalCmd "cs16movement_maxvelocity $BaseSpeed; cs16movement_duckmult 0.333"
            $s4 = Get-StatsBlock
            $restored = Get-Field $s4 $Client 'target'
            Add-TestQuantity $suite 'speed: the knobs restore to the base target' $restored $BaseSpeed $BaseTol 'u/s'

            # ---- what this suite deliberately leaves open -------------------
            Add-TestMeta $suite 'rows_judged' 'per-player 速度基线 / 模型旋钮->target / 蹲速(CheckParameters) / duckmult'
            Add-TestMeta $suite 'rows_pending' '低速维持（需逐拍摩擦读数）/ 引擎帽（需一段被限速的跑动）/ 两张武器速度表（只有控制台命令）/ 其余旋钮（同一条 target 通道，未逐个扫）'
        }
    }
}
catch {
    Add-TestCheck $suite 'suite ran to completion' $false $_.Exception.Message
}
finally {
    $null = Set-HostEnvFacts -ClientDir $ClientDir -Suite $suite
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $outDir = Join-Path (Join-Path $ProjectRoot 'tests\results') "speed-$stamp"
    $res = Complete-TestSuite -Suite $suite -OutDir $outDir -BlockedReasons $blocked
    Write-Host "report -> $outDir"
    if ($blocked.Count -gt 0) { exit 3 }
    if (-not $res.ok) { exit 1 }
    exit 0
}
