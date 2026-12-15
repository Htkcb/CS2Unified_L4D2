<#
.SYNOPSIS
    Release build of the three CS2Unified plugins for the player-facing package.

.DESCRIPTION
    The development tree builds through tools\build.ps1, which accepts warnings and
    writes into build\.  This script is the release gate's build step and differs in
    three ways only:

      1. spcomp runs with -E (warnings are errors).  A release that compiles with a
         warning is a release nobody has read.
      2. The compiled sources are scanned for the development instrumentation this
         branch removed (console commands, trace-log sinks, debug switches).  A hit
         fails the build instead of shipping quietly -- this is the machine check
         behind "no debug output left in the player package".
      3. It writes build\release-manifest.json: per-plugin bytes and SHA-256, so the
         size comparison against the development baseline is reproducible instead of
         quoted from memory.

    What it does NOT do, because spcomp 1.12 offers no such switch: there is no
    "debug symbols" artifact in a .smx to strip.  -z (compression) already defaults
    to 9, the maximum, and no -d/-g flag exists in this compiler.  The plugin is
    byte-identical to a build.ps1 build of the same sources; the size difference in
    this branch comes from the removed source, not from a compiler flag.

.PARAMETER OutputDir
    Where the .smx files go.  Default: build\ (the same place deploy.ps1 reads).

.EXAMPLE
    powershell -File tools\build_release.ps1
#>
[CmdletBinding()]
param(
    [string]$CompilerPath,
    [string]$IncludePath,
    [string]$OutputDir
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
if (-not $OutputDir) { $OutputDir = Join-Path $ProjectRoot 'build' }
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

# ---- compiler ------------------------------------------------------------
$candidates = @(
    $CompilerPath,
    $env:CS2U_SPCOMP,
    (Join-Path (Split-Path -Parent $ProjectRoot) 'Left 4 Dead 2\left4dead2\addons\sourcemod\scripting\spcomp.exe')
) | Where-Object { $_ -and (Test-Path $_) }
if ($candidates.Count -eq 0) {
    $cmd = Get-Command spcomp.exe -ErrorAction SilentlyContinue
    if ($cmd) { $candidates = @($cmd.Source) }
}
if ($candidates.Count -eq 0) { throw 'spcomp.exe not found; pass -CompilerPath' }
$spcomp = $candidates[0]
if (-not $IncludePath) { $IncludePath = Join-Path (Split-Path -Parent $spcomp) 'include' }
if (-not (Test-Path (Join-Path $IncludePath 'sourcemod.inc'))) {
    throw "SourceMod include directory not found: $IncludePath"
}

# ---- the instrumentation this branch removed -----------------------------
# One entry per removed surface, named the way the code names it.  A hit means a
# merge or a cherry-pick brought development instrumentation back into the player
# branch, which is exactly the thing a release build should refuse to hide.
$banned = @(
    @{ Name = 'cs16 test-bed: stats dump';      Pattern = 'sm_cs16_stats|cs16movement_stats_every|CS16_StatsDump' },
    @{ Name = 'cs16 test-bed: anchor/setpos';   Pattern = 'sm_cs16_anchor|sm_cs16_reset|sm_cs16_setpos' },
    @{ Name = 'cs16 test-bed: forcewish/trace'; Pattern = 'sm_cs16_forcewish|sm_cs16_trace|g_iCS16ForceTicks' },
    @{ Name = 'cs16 test-bed: fake buttons';    Pattern = 'sm_cs16_fake|cs16movement_fake|g_iCS16Fake' },
    @{ Name = 'cs16 probe: mv_lift';            Pattern = 'cs16movement_mv_lift|CS16_MvLiftTick|sm_cs16_mvlift' },
    @{ Name = 'cs16 probe: callrate';           Pattern = 'sm_cs16_callrate|g_iCS16PreCalls' },
    @{ Name = 'cs16 probe: air/speed/vt';       Pattern = 'cs16movement_air_probe|cs16movement_speed_probe|cs16movement_vt_probe' },
    @{ Name = 'cs16 probe: gamedata dump';      Pattern = 'sm_cs16_addr' },
    @{ Name = 'cs16 debug switch';              Pattern = 'cs16movement_debug' },
    @{ Name = 'cs16 movement-layer sink';       Pattern = 'sm_cs2m_log|MSTAT ' },
    @{ Name = 'trace-log sink';                 Pattern = 'cs16_trace\.log' },
    @{ Name = 'feel self-tests';                Pattern = 'cs2feel_spreadtest|cs2feel_recoiltest|cs2feel_ballisticstest|SelfTest' },
    @{ Name = 'feel debug switches';            Pattern = 'cs2feel_debug|cs2feel_recoil_log|cs2feel_ballistics_log' },
    @{ Name = 'movement self-test';             Pattern = 'sm_cs2movement_selftest|CS2M_Cmd_SelfTest' },
    @{ Name = 'movement debug switch';          Pattern = 'cs2movement_debug' },
    @{ Name = 'management diagnostics';          Pattern = 'sm_cs2u_diag|sm_cs2u_menudump|sm_cs2u_menuruler|sm_cs2u_menusel' },
    @{ Name = 'management debug switch';        Pattern = 'cs2u_debug' }
)

$srcFiles = Get-ChildItem (Join-Path $ProjectRoot 'src') -Recurse -File -Include *.sp, *.inc
$violations = @()
foreach ($b in $banned) {
    foreach ($f in $srcFiles) {
        $hits = Select-String -Path $f.FullName -Pattern $b.Pattern -AllMatches -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($hits) {
            $violations += ("{0}: {1} ({2}:{3})" -f $b.Name, $b.Pattern,
                $f.FullName.Substring($ProjectRoot.Length + 1), $hits[0].LineNumber)
        }
    }
}
if ($violations.Count -gt 0) {
    $violations | ForEach-Object { Write-Host ("RELEASE-DEBUG-LEFT " + $_) -ForegroundColor Red }
    throw ("release build refused: {0} development instrumentation pattern(s) still present" -f $violations.Count)
}
Write-Host ("RELEASE scan: {0} development patterns absent from {1} source files" -f $banned.Count, $srcFiles.Count)

# ---- compile -------------------------------------------------------------
$targets = @(
    @{ Name = 'cs2unified';  Source = (Join-Path $ProjectRoot 'src\cs2unified.sp') },
    @{ Name = 'cs2movement'; Source = (Join-Path $ProjectRoot 'src\cs2movement.sp') },
    @{ Name = 'cs2feel';     Source = (Join-Path $ProjectRoot 'src\cs2feel.sp') }
)

$manifest = [ordered]@{
    schema     = 'release-build.v1'
    built_at   = (Get-Date).ToString('s')
    compiler   = (& $spcomp -h 2>&1 | Select-Object -First 1)
    flags      = @('-E', '-i <include>', '-i src', '-o <out>')
    plugins    = @()
}

foreach ($t in $targets)
{
    if (-not (Test-Path $t.Source)) { throw ("missing source: " + $t.Source) }
    $out = Join-Path $OutputDir ($t.Name + '.smx')
    if (Test-Path $out) { Remove-Item $out -Force }

    $raw  = & $spcomp -E -i $IncludePath -i (Join-Path $ProjectRoot 'src') $t.Source -o $out 2>&1
    $text = ($raw | Out-String).Trim()
    if ($text) { Write-Host $text }
    if ($LASTEXITCODE -ne 0 -or $text -match 'error \d+:' -or $text -match 'warning \d+:') {
        throw ("release compile failed for {0}: {1}" -f $t.Name, $text)
    }

    $file = Get-Item $out
    $hash = (Get-FileHash $out -Algorithm SHA256).Hash
    Write-Host ("RELEASE OK {0} {1} bytes sha256={2}" -f $t.Name, $file.Length, $hash)
    $manifest.plugins += [ordered]@{ name = $t.Name; bytes = $file.Length; sha256 = $hash }
}

$manifest.total_bytes = 0
foreach ($pl in $manifest.plugins) { $manifest.total_bytes += [int]$pl.bytes }
$manifestPath = Join-Path $OutputDir 'release-manifest.json'
($manifest | ConvertTo-Json -Depth 5) | Set-Content -Path $manifestPath -Encoding UTF8
Write-Host ("RELEASE total={0} bytes manifest={1}" -f $manifest.total_bytes, $manifestPath)
