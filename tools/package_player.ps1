<#
.SYNOPSIS
    Build the player-facing release bundle (runtime files only).

.DESCRIPTION
    tools\package.ps1 is the DEVELOPMENT bundle: it ships docs\, the deploy/uninstall
    scripts and whatever the author's source tree happens to hold, because it doubles
    as a private hand-off.  This script is the player bundle and ships nothing that a
    server operator cannot run:

      left4dead2/addons/sourcemod/plugins/*.smx    the three plugin binaries
      left4dead2/addons/sourcemod/gamedata/*.txt   signatures the plugins bind
      left4dead2/addons/sourcemod/configs/...      cs2feel / cs2unified / weapon tables
      left4dead2/cfg/sourcemod/cs2movement.cfg     the movement layer's cfg
      left4dead2/addons/cs2feel_r2_plugin.vpk      the data-layer VPK
      client/                                       optional client module + launcher
      INSTALL.md, LICENSE, NOTICE, README.md, README.en.md  what to read before installing

    Not shipped: docs\, tests\, tools\, src\, patches\, HANDOVER.md, MEMORY.md,
    AGENTS.md, build\ scratch, and every analysis script.  Those are development
    artifacts; the player bundle is measured against them in the release report.

    The plugin binaries are produced by tools\build_release.ps1, which refuses to
    build while any removed development instrumentation is back in src\.

.PARAMETER Version
    Package version string.  Default: CS2U_VERSION from src\cs2unified.sp.

.PARAMETER SkipBuild
    Reuse the .smx already in build\ instead of rebuilding.

.EXAMPLE
    powershell -File tools\package_player.ps1
#>
[CmdletBinding()]
param(
    [string]$Version = '',
    [string]$CompilerPath,
    [string]$IncludePath,
    [switch]$SkipBuild,
    [string]$DistRoot
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
if (-not $DistRoot) { $DistRoot = Join-Path $ProjectRoot 'dist' }

if (-not $Version) {
    $entry = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'src\cs2unified.sp')
    if ($entry -match '#define\s+CS2U_VERSION\s+"([^"]+)"') { $Version = $Matches[1] }
    if (-not $Version) { throw 'CS2U_VERSION not found in src/cs2unified.sp' }
}

if (-not $SkipBuild) {
    $bargs = @{}
    if ($CompilerPath) { $bargs.CompilerPath = $CompilerPath }
    if ($IncludePath)  { $bargs.IncludePath  = $IncludePath }
    & (Join-Path $PSScriptRoot 'build_release.ps1') @bargs
    if ($LASTEXITCODE -ne 0) { throw 'build_release.ps1 failed; player bundle not built' }
}

$smx = @{}
foreach ($n in 'cs2unified', 'cs2movement', 'cs2feel') {
    $p = Join-Path $ProjectRoot ("build\{0}.smx" -f $n)
    if (-not (Test-Path $p)) { throw ("missing build artifact: {0}; run tools\build_release.ps1" -f $p) }
    $smx[$n] = $p
}

$Stamp = Get-Date -Format 'yyyyMMdd'
$Name  = "CS2Unified_L4D2-player-v$Version-$Stamp"
$Stage = Join-Path $DistRoot $Name
$Zip   = Join-Path $DistRoot ("{0}.zip" -f $Name)

if (Test-Path $Stage) { Remove-Item -LiteralPath $Stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

$L  = Join-Path $Stage 'left4dead2'
$SM = Join-Path $L 'addons\sourcemod'
New-Item -ItemType Directory -Force -Path `
    (Join-Path $SM 'plugins'), (Join-Path $SM 'gamedata'), `
    (Join-Path $SM 'configs\cs2feel'), (Join-Path $SM 'configs\cs2unified'), `
    (Join-Path $L 'cfg\sourcemod'), (Join-Path $L 'addons') | Out-Null

foreach ($n in $smx.Keys) { Copy-Item $smx[$n] (Join-Path $SM ("plugins\{0}.smx" -f $n)) -Force }
Copy-Item (Join-Path $ProjectRoot 'gamedata\*.txt') (Join-Path $SM 'gamedata') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2feel\*') (Join-Path $SM 'configs\cs2feel') -Recurse -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2movement_weapons.cfg') (Join-Path $SM 'configs') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs16movement_weapons.cfg') (Join-Path $SM 'configs') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2unified\cs2unified.cfg') (Join-Path $SM 'configs\cs2unified') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg') (Join-Path $SM 'configs\cs2unified') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2movement.cfg') (Join-Path $L 'cfg\sourcemod\cs2movement.cfg') -Force
$vpk = Join-Path $ProjectRoot 'addon\cs2feel_r2_plugin.vpk'
if (Test-Path $vpk) { Copy-Item $vpk (Join-Path $L 'addons') -Force }

# Optional client half (docs\69/70): the launch helper and the punch module.
$client = Join-Path $ProjectRoot 'client'
if (Test-Path $client) { Copy-Item $client (Join-Path $Stage 'client') -Recurse -Force }

$install = Get-Content (Join-Path $PSScriptRoot 'INSTALL_TEMPLATE.md') -Raw -Encoding UTF8
$install = $install.Replace('@VERSION@', $Version)
[IO.File]::WriteAllText((Join-Path $Stage 'INSTALL.md'), $install, (New-Object System.Text.UTF8Encoding($false)))
foreach ($f in 'LICENSE', 'NOTICE', 'README.md', 'README.en.md') {
    $srcf = Join-Path $ProjectRoot $f
    if (Test-Path -LiteralPath $srcf) { Copy-Item $srcf (Join-Path $Stage $f) -Force }
}

New-Item -ItemType Directory -Force -Path $DistRoot | Out-Null
if (Test-Path $Zip) { Remove-Item $Zip -Force }
Compress-Archive -Path (Join-Path $Stage '*') -DestinationPath $Zip -Force
$zipHash = (Get-FileHash $Zip -Algorithm SHA256).Hash
Set-Content -Path ("{0}.sha256" -f $Zip) -Value ("{0}  {1}" -f $zipHash, (Split-Path -Leaf $Zip)) -Encoding ASCII

# ---- metadata ------------------------------------------------------------
$commit = ''
try { $commit = ([string](& git -C $ProjectRoot rev-parse HEAD 2>$null)).Trim() } catch { }
$branch = ''
try { $branch = ([string](& git -C $ProjectRoot rev-parse --abbrev-ref HEAD 2>$null)).Trim() } catch { }
$dirty = $false
try { $dirty = (@(& git -C $ProjectRoot status --porcelain --untracked-files=no 2>$null).Count -gt 0) } catch { }
$plugins = @()
foreach ($n in $smx.Keys) {
    $plugins += [ordered]@{
        name   = $n
        bytes  = (Get-Item $smx[$n]).Length
        sha256 = (Get-FileHash $smx[$n] -Algorithm SHA256).Hash
    }
}
$files  = Get-ChildItem $Stage -Recurse -File
$meta = [ordered]@{
    schema       = 'player-package.v1'
    version      = $Version
    branch       = $branch
    built_commit = $commit
    built_from_commit = $commit
    built_dirty  = [bool]$dirty
    built_at     = (Get-Date).ToString('s')
    plugins      = $plugins
    plugin_bytes = ($plugins | ForEach-Object { [int]$_.bytes } | Measure-Object -Sum).Sum
    stage_files  = $files.Count
    stage_bytes  = ($files | ForEach-Object { [int]$_.Length } | Measure-Object -Sum).Sum
    zip_bytes    = (Get-Item $Zip).Length
    zip_sha256   = $zipHash
}
$metaPath = ("{0}.meta.json" -f $Zip)
($meta | ConvertTo-Json -Depth 5) | Set-Content -Path $metaPath -Encoding UTF8

Write-Host ("PLAYER-PKG {0}" -f $Zip)
Write-Host ("PLAYER-PKG plugins_bytes={0} stage_files={1} stage_bytes={2} zip_bytes={3}" -f `
    $meta.plugin_bytes, $meta.stage_files, $meta.stage_bytes, $meta.zip_bytes)
Write-Host ("PLAYER-PKG sha256={0} meta={1}" -f $zipHash, (Split-Path -Leaf $metaPath))
