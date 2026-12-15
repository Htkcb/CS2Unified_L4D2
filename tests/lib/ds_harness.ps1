# tests/lib/ds_harness.ps1 -- shared rig for the runtime suites.
#
# Dot-source it; nothing here executes at load time.
#
#   . "$PSScriptRoot\lib\ds_harness.ps1"
#
# Provides:
#   * server lifecycle (start / wait until the plugin really answers / stop)
#   * an RCON wrapper with retries (the first AUTH can race rcon_password)
#   * a tiny check recorder that writes BOTH a human markdown report and a
#     machine-readable JSON result, so tools\ci.ps1 can assert on it
#
# Environment overrides (CI on another box):
#   CS2U_DS_DIR, CS2U_DS_HOST, CS2U_DS_PORT
#
# Why the assertions live in the suites and not in ci.ps1: a suite knows what it
# just did (it set 0.50 and expects 0.6666); ci.ps1 only aggregates verdicts.

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:DsRoot   = if ($env:CS2U_DS_DIR)  { $env:CS2U_DS_DIR }  else { '' }
$script:DsHost   = if ($env:CS2U_DS_HOST) { $env:CS2U_DS_HOST } else { '' }
$script:DsPort   = if ($env:CS2U_DS_PORT) { [int]$env:CS2U_DS_PORT } else { 27016 }
$script:RconPs1  = Join-Path $script:RepoRoot 'tests\rcon.ps1'

# Tick mods parked by -NoTickMod.  They are Metamod plugins (.vdf next to the
# addons folder), so renaming the .vdf is the only way to get a real 30 Hz
# server without uninstalling anything.
$script:TickModParked = @()

# Runtime facts captured by Start-DsServer so a result can say which map and
# tickrate its numbers came from (measure.v2, docs\26 P0).
$script:Cs2uRunMap  = $null
$script:Cs2uRunTick = $null
# Plugin list captured while the server is still alive: the suites stop srcds in
# their finally block BEFORE Complete-TestSuite runs, so a live RCON read there
# would always come back empty.
$script:Cs2uPlugins = $null

function Get-DsRoot     { return $script:DsRoot }
function Get-DsEndpoint { return ('{0}:{1}' -f $script:DsHost, $script:DsPort) }
function Get-RepoRoot   { return $script:RepoRoot }

function Get-ExpectedManagedParamCount {
    # The suites must compare against what the source declares, not a number
    # frozen on the day they were written: water/weapons hardcoded 39 and kept
    # failing silently after 1.0.20 raised it to 51/52.
    $p = Join-Path $script:RepoRoot 'src\cs2u_params.sp'
    if (-not (Test-Path -LiteralPath $p)) { return -1 }
    $t = Get-Content -Raw -Encoding UTF8 $p
    return ([regex]::Matches($t, 'CS2U_ParamAdd\("')).Count
}

function Get-Cs2uVersion {
    $src = Get-Content -Raw -Encoding UTF8 (Join-Path $script:RepoRoot 'src\cs2unified.sp')
    if ($src -match '#define\s+CS2U_VERSION\s+"([^"]+)"') { return $Matches[1] }
    throw 'CS2U_VERSION not found in src/cs2unified.sp'
}

function Get-DsConsoleLog { return (Join-Path $script:DsRoot 'left4dead2\console.log') }

# A detached srcds dies with its parent shell on this box, so two suites can
# never share one: refuse instead of silently killing whatever is running.
function Assert-DsIdle {
    $running = @(Get-Process srcds -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        throw ("an srcds process is already running (pid {0}); stop it first, or pass -Force" -f ($running[0].Id))
    }
}

function Stop-DsServer {
    Get-Process srcds -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    # Give the kernel a moment to release 27016: a new instance started in the
    # same second can exit before it ever creates console.log, which then looks
    # like "the plugin never loaded".
    for ($i = 0; $i -lt 30; $i++) {
        if (-not (Get-Process srcds -ErrorAction SilentlyContinue) -and -not (Test-DsPort -TimeoutMs 300)) { break }
        Start-Sleep -Seconds 1
    }
    # Measured 2026-11-08: a srcds started within ~5 s of a force-kill sometimes
    # hangs before it prints anything past "Network: IP" (process alive, no
    # listener, no log growth). Waiting a few seconds after the port is free is
    # what makes the next boot deterministic.
    Start-Sleep -Seconds 6
    # Always put the tick mods back: a suite that dies mid-run must not leave
    # the dedicated server permanently stuck at 30 Hz.
    Restore-DsTickMods
}

function Restore-DsTickMods {
    foreach ($vdf in $script:TickModParked) {
        $parked = "$vdf.notick"
        if ((Test-Path -LiteralPath $parked) -and -not (Test-Path -LiteralPath $vdf)) {
            Rename-Item -LiteralPath $parked -NewName (Split-Path -Leaf $vdf)
        }
    }
    $script:TickModParked = @()
}

# -condebug appends, so a stale "LOAD version=" from a previous boot would make
# Wait-DsReady return immediately.  Rotate it before every start.
function Reset-DsConsoleLog {
    $log = Get-DsConsoleLog
    if (Test-Path $log) {
        $prev = "$log.prev"
        Remove-Item $prev -ErrorAction SilentlyContinue
        Move-Item -LiteralPath $log -Destination $prev -Force
    }
}

function Start-DsServer {
    param(
        [Parameter(Mandatory)][string]$Map,
        # 64 is the project default; 30 is used to prove the environment
        # adaptation actually produces a different recommendation.
        [int]$Tickrate = 64,
        # Park l4dtoolz.vdf / tickrate_enabler.vdf so the server really runs at
        # the engine default.  -tickrate alone proves nothing: the tick
        # enhancers are the thing that overrides it.
        [switch]$NoTickMod
    )

    $exe = Join-Path $script:DsRoot 'srcds.exe'
    if (-not (Test-Path $exe)) { throw "srcds.exe not found: $exe" }
    $pw = $env:CS2U_RCON_PASSWORD
    if (-not $pw) { throw 'CS2U_RCON_PASSWORD is required to launch the dedicated server.' }

    if ($NoTickMod) {
        foreach ($name in @('l4dtoolz', 'tickrate_enabler')) {
            $vdf = Join-Path $script:DsRoot ("left4dead2\addons\{0}.vdf" -f $name)
            if (Test-Path -LiteralPath $vdf) {
                Rename-Item -LiteralPath $vdf -NewName ("{0}.vdf.notick" -f $name)
                $script:TickModParked += $vdf
                Write-Host ("tick mod parked: {0}" -f $vdf)
            }
        }
    }

    Reset-DsConsoleLog
    # Distinct names: suites are free to reuse $Map/$map for their own tables
    # (weapons_runtime keeps a weapon-speed hashtable in $map), and a shared
    # name made the fingerprint record that hashtable as the map name.
    $script:Cs2uRunMap = [string]$Map
    $script:Cs2uRunTick = [int]$Tickrate
    # NOTE: no -RedirectStandardOutput here.  On Windows PowerShell 5.1 that
    # switch makes Start-Process rebuild the environment block and it throws
    # "duplicate key http_proxy / HTTP_PROXY" on this box.  The engine writes
    # its own console.log (-condebug), which is what every assertion uses.
    # -console (NOT -noconsole): measured 2026-12-08, headless mode reaches
    # VAC in 15 s but then stalls at map load forever -- srcds needs its
    # console window to pump messages.  The wedge episodes are therefore NOT
    # fixable by hiding the window; see docs/24 (bed status).
    $proc = Start-Process $exe -WorkingDirectory $script:DsRoot -PassThru -ArgumentList @(
        '-console', '-game', 'left4dead2', '-insecure',
        '-port', "$($script:DsPort)", '-tickrate', "$Tickrate", '-condebug', '-nobreakpad',
        '+rcon_password', $pw, '+map', $Map, 'coop', '+exec', 'server.cfg'
    )
    # An instance that dies within 4 s leaves no console.log and no listener:
    # without this the caller just waits out its whole budget and reports
    # "the plugin never answered".
    Start-Sleep -Seconds 4
    if ($proc.HasExited) {
        throw ("srcds exited immediately (code {0}); tickrate={1} noTickMod={2} map={3}" -f `
            $proc.ExitCode, $Tickrate, $NoTickMod.IsPresent, $Map)
    }

    return $proc
}

# Ready means "the plugin answers RCON", not "the port is open": the port opens
# before rcon_password is applied, and a too-early AUTH counts against
# sv_rcon_maxfailures.
#
# The listener is ALSO not continuously open: during Host_NewGame the engine
# tears it down and rebinds (measured 2026-11-07 on this box: a 5-15 s window
# right after LOAD). A probe landing in that window looks exactly like "the
# plugin is dead", so the wait gates on a raw TCP connect first and only then
# spends an RCON attempt.
function Test-DsPort {
    param([int]$TimeoutMs = 700)
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $iar = $c.BeginConnect($script:DsHost, $script:DsPort, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs)) { $c.Close(); return $false }
        $c.EndConnect($iar)
        $c.Close()
        return $true
    } catch {
        return $false
    }
}

# Self-healing bed IP: the machine's LAN address MOVES (DHCP renewal + a
# Host adapters can change address between runs; re-point from the server
# and every RCON probe then hit the stale address while the bed was up on the
# new one -- that is most of what the "Host_NewGame hang" episodes actually
# were).  The server prints its bind in console.log; trust that over the
# configured host.  Called from Start-DsServer AND from every Wait-DsReady
# poll, because the line can appear (and the address can change) long after
# the process started.
function Update-DsHostFromLog {
    $bootLog = Join-Path $script:DsRoot 'left4dead2\console.log'
    if (-not (Test-Path -LiteralPath $bootLog)) { return }
    foreach ($line in (Get-Content -LiteralPath $bootLog -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ($line -match 'Network: IP (\d+\.\d+\.\d+\.\d+)') {
            if ($Matches[1] -ne $script:DsHost) {
                Write-Host ("[ds_harness] bed IP moved: {0} -> {1}; re-pointing RCON" -f $script:DsHost, $Matches[1])
                $script:DsHost = $Matches[1]
                $env:CS2U_DS_HOST = $script:DsHost
            }
            break
        }
    }
}

function Wait-DsReady {
    param([int]$TimeoutSec = 200, [int]$LoadTimeoutSec = 150)

    $log = Get-DsConsoleLog
    $start = Get-Date
    $loadDeadline = $start.AddSeconds($LoadTimeoutSec)
    $deadline = $start.AddSeconds($TimeoutSec)

    $loaded = $false
    while ((Get-Date) -lt $loadDeadline) {
        Update-DsHostFromLog
        if (Test-Path $log) {
            $t = Get-Content $log -Tail 400 -ErrorAction SilentlyContinue
            if ($t -match 'CS2Unified\] LOAD version=') { $loaded = $true; break }
        }
        if (-not (Get-Process srcds -ErrorAction SilentlyContinue)) { return $false }
        Start-Sleep -Seconds 3
    }
    if (-not $loaded) { return $false }

    Start-Sleep -Seconds 12   # OnConfigsExecuted + the persisted-settings timer
    while ((Get-Date) -lt $deadline) {
        Update-DsHostFromLog
        if (-not (Get-Process srcds -ErrorAction SilentlyContinue)) { return $false }
        if (Test-DsPort) {
            $probe = Invoke-Rcon @('sm_cs2u_status') -Attempts 2
            if ($probe -match 'CS2Unified') {
                # Snapshot the plugin list while the server is definitely alive;
                # suites stop srcds before the result file is written.
                $read = Read-SmPluginList
                if ($read.list.Count -gt 0) { $script:Cs2uPlugins = @($read.list) }
                return $true
            }
        }
        Start-Sleep -Seconds 5
    }
    return $false
}

function Invoke-Rcon {
    param([Parameter(Mandatory)][string[]]$Commands, [int]$Attempts = 4)

    $text = ''
    for ($i = 1; $i -le $Attempts; $i++) {
        # Do not burn an RCON attempt (or an auth failure) on a closed listener.
        if (-not (Test-DsPort)) {
            if ($i -lt $Attempts) { Start-Sleep -Seconds 3; continue }
            return 'RCON ERROR: port closed'
        }
        try {
            # Pass the RCON secret through the environment; no credential file is
            # read or written by the public test rig.
            $rconArgs = @{
                Server  = $script:DsHost
                Port    = $script:DsPort
                Command = $Commands
            }
            if ($env:CS2U_RCON_PASSWORD) { $rconArgs['Password'] = $env:CS2U_RCON_PASSWORD }
            $text = & $script:RconPs1 @rconArgs 2>&1 | Out-String
            $text = $text.TrimEnd()
            # rcon.ps1 prints "### <command>" once per command it actually sent.
            # Requiring one marker per command is what catches a HALF response
            # (socket died after the first of two commands): that used to slip
            # through because a single marker looked like success, and the caller
            # then asserted on the second command's silence.
            $markers = ([regex]::Matches($text, '(?m)^### ')).Count
            $ok = $text -and ($markers -eq $Commands.Count) -and ($text -notmatch 'RCON AUTH FAILED')
            if ($ok) { return $text }
        } catch {
            $text = ("RCON ERROR: {0}" -f $_.Exception.Message)
        }
        if ($i -lt $Attempts) { Start-Sleep -Seconds 3 }
    }
    return $text
}

function Get-DsLogLines {
    param([string]$Pattern, [int]$Tail = 400, [int]$Last = 40)
    $log = Get-DsConsoleLog
    if (-not (Test-Path $log)) { return @() }
    return @(Get-Content $log -Tail $Tail | Where-Object { $_ -match $Pattern } | Select-Object -Last $Last)
}

# LogMessage() output (the ACTION telemetry, module state dumps) goes to
# addons/sourcemod/logs/L<date>.log, NOT to console.log -- which is where the
# "was this edit recorded" questions have to look.
function Get-SmLogPath {
    return (Join-Path $script:DsRoot ('left4dead2\addons\sourcemod\logs\L{0}.log' -f (Get-Date -Format 'yyyyMMdd')))
}

function Get-SmLogLines {
    param([string]$Pattern, [int]$Last = 60)
    $log = Get-SmLogPath
    if (-not (Test-Path $log)) { return @() }
    return @(Get-Content $log -Encoding UTF8 | Where-Object { $_ -match $Pattern } | Select-Object -Last $Last)
}

# ---- result recorder -----------------------------------------------------

# ---- fingerprint (measure.v2, docs\26 P0) --------------------------------
# A number is only comparable when you know which commit, which smx/vpk and
# which map/tickrate produced it.  Every field is optional on purpose: a
# missing one makes the suite UNVERIFIED, it never crashes the run.

function Get-GitFingerprint {
    $fp = [pscustomobject]@{ commit = $null; branch = $null; dirty = $null; dirty_override = [bool]$env:CS2U_ALLOW_DIRTY }
    try {
        $commit = (& git -C $script:RepoRoot rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -eq 0 -and $commit) { $fp.commit = ([string]$commit).Trim() }
    } catch { }
    try {
        $branch = (& git -C $script:RepoRoot rev-parse --abbrev-ref HEAD 2>$null)
        if ($LASTEXITCODE -eq 0 -and $branch) { $fp.branch = ([string]$branch).Trim() }
    } catch { }
    try {
        $status = @(& git -C $script:RepoRoot status --porcelain 2>$null)
        # tests\results is the suite's own output; counting it would make every
        # run dirty.  Anything else untracked still counts.
        $relevant = @($status | Where-Object { $_ -notmatch '^\?\?\s+tests[\\/]results[\\/]' })
        $fp.dirty = ($relevant.Count -gt 0)
    } catch { }
    return $fp
}

function Get-VersionFingerprint {
    $fp = [pscustomobject]@{ cs2u = $null; feel = $null; movement = $null }
    try { $fp.cs2u = Get-Cs2uVersion } catch { }
    # docs\54 stage C/D moved both macros OUT of the generated trees: CS2M_VERSION
    # went to the shared constants include with the other cross-package constants,
    # and CS2F_VERSION followed in stage D step 1 (patches\feel_constants). The
    # generated trees are upstream code -- sync_sources.ps1 rewrites them, so a
    # version macro must not live there any more.
    #
    # This reader kept looking in src\feel + src\movement, so since the split every
    # client measurement reported "fingerprint missing: version.feel,
    # version.movement" and the whole run was UNVERIFIED -- a silently degraded
    # evidence chain, found 2026-12-11 when a K1 run came back with 11 passes and
    # no usable record.
    $pairs = @(
        @{ path = 'src\cs2movement_constants.inc'; macro = 'CS2F_VERSION'; field = 'feel' },
        @{ path = 'src\cs2movement_constants.inc'; macro = 'CS2M_VERSION'; field = 'movement' }
    )
    foreach ($p in $pairs) {
        $full = Join-Path $script:RepoRoot $p.path
        if (-not (Test-Path -LiteralPath $full)) { continue }
        $text = Get-Content -Raw -Encoding UTF8 $full
        if ($text -match ('#define\s+' + $p.macro + '\s+"([^"]+)"')) { $fp.($p.field) = $Matches[1] }
    }
    return $fp
}

function Get-FileFingerprint([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    return [pscustomobject]@{
        bytes  = (Get-Item -LiteralPath $Path).Length
        sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    }
}

function Get-ArtifactFingerprint {
    $fp = [pscustomobject]@{ smx = $null; vpk = $null; gamedata = @() }
    $fp.smx = Get-FileFingerprint (Join-Path $script:RepoRoot 'build\cs2unified.smx')
    $fp.vpk = Get-FileFingerprint (Join-Path $script:RepoRoot 'addon\cs2feel_r2_plugin.vpk')
    foreach ($name in @('l4d2_cs2feel.txt', 'cs2movement.txt')) {
        $p = Join-Path $script:RepoRoot ("gamedata\{0}" -f $name)
        if (Test-Path -LiteralPath $p) {
            $fp.gamedata += [pscustomobject]@{ name = $name; sha256 = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
        }
    }
    return $fp
}

function Read-SmPluginList {
    $out = [pscustomobject]@{ list = @(); error = $null }
    try {
        $r = Invoke-Rcon @('sm plugins list')
        $list = @()
        foreach ($line in ([string]$r -split "`r?`n")) {
            # 1.12 prints:  01 "SourceMod" (1.12.0.7210) by AlliedModders LLC
            # (older builds wrapped the index in brackets; accept both)
            if ($line -match '^\s*\[?\s*(\d{1,3})\s*\]?\s+"([^"]+)"\s*(?:\(([^)]*)\))?') {
                if ($Matches[3]) { $list += ("{0} ({1})" -f $Matches[2], $Matches[3]) }
                else { $list += [string]$Matches[2] }
            }
        }
        if ($list.Count -eq 0 -and ([string]$r) -notmatch '(?i)plugins?\s+(list|for)') {
            $out.error = 'sm plugins list returned no parseable rows'
        }
        $out.list = $list
    } catch {
        $out.error = $_.Exception.Message
    }
    return $out
}

# ---- client-hosted (listen) facts -----------------------------------------
# The DS suites get map / tickrate / plugin list over RCON.  A client-hosted run has no
# RCON, so the same three facts come from the plugins' own logs -- and the record has to
# say which channel it used, otherwise Get-EnvFingerprint reports "fingerprint missing"
# on a run whose numbers were perfectly good (measured 2026-12-12 23:20: four PASS checks,
# verdict UNVERIFIED only because env.map/tickrate/plugins were empty).
#
#   map       errors_<date>.log        Info (map "c1m1_hotel")
#   tickrate  L<date>.log              hz=64      (the tickrate gate line)
#   plugins   L<date>.log              [name.smx] prefixes -- i.e. plugins that LOGGED.
#                                     A plugin that never logs is not in this list; the
#                                     record says so instead of pretending it is complete.
#
# Also records every dirty path that is NOT a testsesults artefact, so an untracked
# directory from another session can be acknowledged explicitly instead of silently
# downgrading the run to UNVERIFIED.
function Set-HostEnvFacts {
    param(
        [Parameter(Mandatory)][string]$ClientDir,
        $Suite
    )

    $logs = Join-Path $ClientDir 'left4dead2\addons\sourcemod\logs'
    $stamp = Get-Date -Format 'yyyyMMdd'
    $mainLog = Join-Path $logs "L$stamp.log"
    $errLog  = Join-Path $logs "errors_$stamp.log"

    # The map comes from the MAIN log's map-change banner, not from the errors log.
    # The errors log's "Info (map ...)" header is only rewritten when something is
    # written to it, so it names the map at the last ERROR -- on 2026-12-13 that made
    # every record from 00:33 onwards claim c3m1_plankcountry while the bed was on
    # c1m1_hotel (owner caught it; the whole "the swamp ate 45 u/s" story came out of
    # that stale fact).  Falls back to the errors log only when the banner is absent.
    $map = $null
    if (Test-Path $mainLog) {
        $hit = (Get-Content -Encoding UTF8 $mainLog | Where-Object { $_ -match 'Mapchange to ([A-Za-z0-9_]+)' } | Select-Object -Last 1)
        if ($hit) { $map = [regex]::Match($hit, 'Mapchange to ([A-Za-z0-9_]+)').Groups[1].Value }
    }
    if (-not $map -and (Test-Path $errLog)) {
        $hit = (Get-Content -Encoding UTF8 $errLog | Where-Object { $_ -match 'Info \(map "([^"]+)"\)' } | Select-Object -Last 1)
        if ($hit) { $map = [regex]::Match($hit, 'Info \(map "([^"]+)"\)').Groups[1].Value }
    }
    $tick = $null
    $plugins = @()
    if (Test-Path $mainLog) {
        $text = Get-Content -Encoding UTF8 $mainLog
        $hit = ($text | Where-Object { $_ -match 'hz=(\d+)' } | Select-Object -Last 1)
        if ($hit) { $tick = [regex]::Match($hit, 'hz=(\d+)').Groups[1].Value }
        $plugins = @($text | ForEach-Object {
                        $m = [regex]::Match($_, '\[([A-Za-z0-9_.-]+\.smx)\]')
                        if ($m.Success) { $m.Groups[1].Value }
                    } | Sort-Object -Unique)
    }

    $script:Cs2uRunMap = $map
    $script:Cs2uRunTick = $tick
    $script:Cs2uPlugins = $plugins
    $script:Cs2uRunEndpoint = 'client-hosted'

    if ($null -ne $Suite) {
        Add-TestMeta $Suite 'env_facts' ("map={0} tickrate={1} plugins={2}" -f `
            $map, $tick, (($plugins -join ',')))
        Add-TestMeta $Suite 'env_channel' 'client logs (no RCON on a listen host); plugins = those that logged'
    }

    # Dirty paths other than our own results: acknowledge them by name.
    try {
        $status = @(& git -C $script:RepoRoot status --porcelain 2>$null)
        $other = @($status | Where-Object { $_ -notmatch '^\?\?\s+tests[\\/]results[\\/]' })
        if ($other.Count -gt 0) {
            if ($null -ne $Suite) { Add-TestMeta $Suite 'dirty_paths' (($other | ForEach-Object { $_.Trim() }) -join ' | ') }
            $env:CS2U_ALLOW_DIRTY = '1'
        }
    } catch { }

    return [pscustomobject]@{ map = $map; tickrate = $tick; plugins = $plugins }
}

function Get-EnvFingerprint {
    $fp = [pscustomobject]@{
        endpoint       = (Get-DsEndpoint)
        map            = $script:Cs2uRunMap
        tickrate       = $script:Cs2uRunTick
        plugins        = @()
        plugins_error  = $null
    }
    if ($null -ne $script:Cs2uPlugins) {
        $fp.plugins = @($script:Cs2uPlugins)
    } else {
        $read = Read-SmPluginList
        $fp.plugins = @($read.list)
        $fp.plugins_error = $read.error
    }
    if ($fp.plugins.Count -eq 0 -and -not $fp.plugins_error) {
        $fp.plugins_error = 'sm plugins list returned no parseable rows'
    }
    return $fp
}

function Get-RunFingerprint {
    $git = Get-GitFingerprint
    $ver = Get-VersionFingerprint
    $art = Get-ArtifactFingerprint
    $envfp = Get-EnvFingerprint

    $missing = @()
    if (-not $git.commit) { $missing += 'git.commit' }
    if ($null -eq $git.dirty) { $missing += 'git.dirty' }
    if (-not $ver.cs2u) { $missing += 'version.cs2u' }
    if (-not $ver.feel) { $missing += 'version.feel' }
    if (-not $ver.movement) { $missing += 'version.movement' }
    if ($null -eq $art.smx) { $missing += 'artifact.smx' }
    if ($null -eq $art.vpk) { $missing += 'artifact.vpk' }
    if ($art.gamedata.Count -lt 2) { $missing += 'artifact.gamedata' }
    if (-not $envfp.map) { $missing += 'env.map' }
    if (-not $envfp.tickrate) { $missing += 'env.tickrate' }
    if ($envfp.plugins_error) { $missing += 'env.plugins' }
    elseif ($envfp.plugins.Count -eq 0) { $missing += 'env.plugins' }

    return [pscustomobject]@{
        schema   = 'measure.v2'
        git      = $git
        version  = $ver
        artifact = $art
        env      = $envfp
        complete = ($missing.Count -eq 0)
        missing  = $missing
    }
}

function New-TestSuite {
    param([string]$Name, [string]$Title)
    return [pscustomobject]@{
        name     = $Name
        title    = $Title
        started  = (Get-Date)
        finished = $null
        ok       = $true
        checks   = (New-Object System.Collections.Generic.List[object])
        sections = (New-Object System.Collections.Generic.List[object])
        meta     = (New-Object System.Collections.Generic.List[object])
    }
}

function Add-TestMeta {
    param($Suite, [string]$Key, [string]$Value)
    $Suite.meta.Add([pscustomobject]@{ key = $Key; value = $Value })
}

function Add-TestCheck {
    param($Suite, [string]$Name, [bool]$Ok, [string]$Detail = '')

    $Suite.checks.Add([pscustomobject]@{ name = $Name; ok = $Ok; detail = $Detail })
    if (-not $Ok) { $Suite.ok = $false }

    $tag = if ($Ok) { 'PASS' } else { 'FAIL' }
    $col = if ($Ok) { 'Green' } else { 'Red' }
    $line = if ($Detail) { "  $tag  $Name ($Detail)" } else { "  $tag  $Name" }
    Write-Host $line -ForegroundColor $col
}

# A check whose PASS is computed here, not by the caller (docs\26 R1 and R5).
#
# Add-TestCheck takes a boolean the script already decided, which is how the
# suites ended up with "PASS = whatever the author typed".  This variant makes
# the record carry expected / tolerance / unit / actual, and derives the verdict
# with the same rule the documents state:
#
#   Kind abs  |actual - expected| <= tolerance      (a number that should sit at a value)
#   Kind ge   actual >= expected - tolerance        (a floor: "at least this many")
#   Kind le   actual <= expected + tolerance        (a ceiling)
#
# Out-of-tolerance is FAIL, never UNVERIFIED (docs\26 R5).  A missing actual is
# the caller's problem: pass NaN and the check fails loudly instead of silently
# comparing against 0.
function Add-TestQuantity {
    param(
        $Suite,
        [string]$Name,
        [double]$Actual,
        [double]$Expected,
        [double]$Tolerance = 0.0,
        [string]$Unit = '',
        [ValidateSet('abs', 'ge', 'le')][string]$Kind = 'abs',
        [string]$Raw = ''
    )

    $ok = $false
    if ([double]::IsNaN($Actual) -or [double]::IsInfinity($Actual)) {
        $ok = $false
    } else {
        switch ($Kind) {
            'ge' { $ok = ($Actual -ge ($Expected - $Tolerance)) }
            'le' { $ok = ($Actual -le ($Expected + $Tolerance)) }
            default { $ok = ([math]::Abs($Actual - $Expected) -le $Tolerance) }
        }
    }

    $delta = $Actual - $Expected
    $rel = 0.0
    if (-not [double]::IsNaN($Actual) -and $Expected -ne 0) { $rel = [math]::Round(($delta / [math]::Abs($Expected)) * 100, 1) }
    $detail = if ([double]::IsNaN($Actual) -or [double]::IsInfinity($Actual)) {
        'actual missing'
    } elseif ($Kind -eq 'ge') {
        ("actual={0}{1} floor>={2}{1} delta={3} ({4}%)" -f $Actual, $Unit, ($Expected - $Tolerance), [math]::Round($delta, 3), $rel)
    } elseif ($Kind -eq 'le') {
        ("actual={0}{1} ceiling<={2}{1} delta={3} ({4}%)" -f $Actual, $Unit, ($Expected + $Tolerance), [math]::Round($delta, 3), $rel)
    } else {
        ("actual={0}{1} expected={2}{1} +/-{3}{1} delta={4} ({5}%)" -f $Actual, $Unit, $Expected, $Tolerance, [math]::Round($delta, 3), $rel)
    }

    $Suite.checks.Add([pscustomobject]@{
        name      = $Name
        ok        = $ok
        detail    = $detail
        actual    = $Actual
        expected  = $Expected
        tolerance = $Tolerance
        unit      = $Unit
        kind      = $Kind
        delta     = $delta
        rel_pct   = $rel
        raw       = $Raw
    })
    if (-not $ok) { $Suite.ok = $false }

    $tag = if ($ok) { 'PASS' } else { 'FAIL' }
    $col = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("  {0}  {1} ({2})" -f $tag, $Name, $detail) -ForegroundColor $col
}

# Record a command output block for the human report (not asserted on).
function Add-TestSection {
    param($Suite, [string]$Title, [string]$Text)
    $Suite.sections.Add([pscustomobject]@{ title = $Title; text = $Text })
}

function Complete-TestSuite {
    param(
        $Suite,
        [Parameter(Mandatory)][string]$OutDir,
        # BLOCKED is not FAIL and not PASS: the measurement never became
        # possible (no client, input did not reach the game, the bed could not be
        # identified).  docs\26 section 5: judge BLOCKED and do NOT emit numbers.
        # The caller passes the reasons; any recorded number then has no verdict.
        [string[]]$BlockedReasons = @()
    )

    $Suite.finished = Get-Date
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

    $passed = @($Suite.checks | Where-Object { $_.ok }).Count
    $failed = @($Suite.checks | Where-Object { -not $_.ok }).Count

    # measure.v2: a suite with failing checks is FAIL; a suite whose run cannot
    # be identified (no commit / no artifact / no map-tickrate-plugin set) is
    # UNVERIFIED and must not be counted as a pass.
    $fp = Get-RunFingerprint
    $verdict = 'PASS'
    $reasons = @()
    if ($BlockedReasons.Count -gt 0) {
        $verdict = 'BLOCKED'
        $reasons += $BlockedReasons
    }
    elseif ($failed -gt 0) {
        $verdict = 'FAIL'
        $reasons += ("{0} check(s) failed" -f $failed)
    } else {
        if (-not $fp.complete) {
            $verdict = 'UNVERIFIED'
            $reasons += ("fingerprint missing: {0}" -f ($fp.missing -join ', '))
        }
        # Evidence must be reproducible: a dirty tree means the numbers may not
        # exist in any commit.  Exploratory runs can opt out and stay UNVERIFIED.
        if ($fp.git.dirty -and -not $fp.git.dirty_override) {
            $verdict = 'UNVERIFIED'
            $reasons += 'git tree dirty (commit first, or set CS2U_ALLOW_DIRTY=1 for an exploratory run)'
        }
    }

    $md = New-Object System.Collections.Generic.List[string]
    $md.Add(("# {0}" -f $Suite.title))
    $md.Add('')
    $md.Add(("- started: {0:yyyy-MM-dd HH:mm:ss}" -f $Suite.started))
    $md.Add(("- finished: {0:yyyy-MM-dd HH:mm:ss}" -f $Suite.finished))
    $md.Add(("- endpoint: {0}" -f (Get-DsEndpoint)))
    foreach ($m in $Suite.meta) { $md.Add(("- {0}: {1}" -f $m.key, $m.value)) }
    $md.Add('')
    $md.Add(("- verdict: **{0}**{1}" -f $verdict, $(if ($reasons.Count -gt 0) { ' -- ' + ($reasons -join '; ') } else { '' })))
    if ($verdict -eq 'BLOCKED') {
        $md.Add('- blocked: no number in this record is a measurement result -- the run never became measurable (docs\26 section 5)')
    }
    $md.Add(("- git: {0} ({1}){2}" -f $fp.git.commit, $fp.git.branch, $(if ($fp.git.dirty) { ' DIRTY' } else { '' })))
    $md.Add(("- versions: cs2u={0} feel={1} movement={2}" -f $fp.version.cs2u, $fp.version.feel, $fp.version.movement))
    if ($fp.artifact.smx) { $md.Add(("- artifact: smx {0} B sha256 {1}" -f $fp.artifact.smx.bytes, $fp.artifact.smx.sha256)) }
    if ($fp.artifact.vpk) { $md.Add(("- artifact: vpk sha256 {0}" -f $fp.artifact.vpk.sha256)) }
    foreach ($g in $fp.artifact.gamedata) { $md.Add(("- gamedata: {0} sha256 {1}" -f $g.name, $g.sha256)) }
    $md.Add(("- env: {0} map={1} tickrate={2} plugins={3}" -f $fp.env.endpoint, $fp.env.map, $fp.env.tickrate, $fp.env.plugins.Count))
    if ($fp.env.plugins_error) { $md.Add(("- env note: sm plugins list failed: {0}" -f $fp.env.plugins_error)) }
    $md.Add('')
    $md.Add(("## Checks ({0} passed / {1} failed)" -f $passed, $failed))
    $md.Add('')
    $md.Add('| # | check | result | detail |')
    $md.Add('|---:|---|---|---|')
    $i = 1
    foreach ($c in $Suite.checks) {
        $md.Add(("| {0} | {1} | {2} | {3} |" -f $i, $c.name, $(if ($c.ok) { 'PASS' } else { '**FAIL**' }), $c.detail))
        $i++
    }
    foreach ($s in $Suite.sections) {
        $md.Add('')
        $md.Add(("## {0}" -f $s.title))
        $md.Add('```')
        $md.Add($s.text)
        $md.Add('```')
    }
    $md.Add('')

    $mdPath = Join-Path $OutDir ("{0}.md" -f $Suite.name)
    [System.IO.File]::WriteAllText($mdPath, (($md -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))

    $result = [pscustomobject]@{
        schema    = $fp.schema
        name      = $Suite.name
        title     = $Suite.title
        ok        = ($verdict -eq 'PASS')
        blocked   = ($verdict -eq 'BLOCKED')
        verdict   = $verdict
        reasons   = $reasons
        fingerprint = $fp
        started   = $Suite.started.ToString('o')
        finished  = $Suite.finished.ToString('o')
        endpoint  = (Get-DsEndpoint)
        passed    = $passed
        failed    = $failed
        checks    = $Suite.checks
    }
    $jsonPath = Join-Path $OutDir ("{0}.json" -f $Suite.name)
    [System.IO.File]::WriteAllText($jsonPath, ($result | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))

    Write-Host ("RESULT {0}: {1} passed / {2} failed  -> {3}" -f $Suite.name, $passed, $failed, $mdPath) `
        -ForegroundColor $(if ($failed -eq 0) { 'Green' } else { 'Red' })
    return $result
}
