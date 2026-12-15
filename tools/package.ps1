<#
.SYNOPSIS
    Build a self-contained release package for a Left 4 Dead 2 server.

.DESCRIPTION
    Runs tools/verify.ps1 (unless -SkipVerify), then stages:

      <stage>/left4dead2/...        ready-to-copy server tree
      <stage>/build/configs/gamedata/addon/tools   for tools\deploy.ps1
      <stage>/docs, README.md, README.en.md, INSTALL.md, LICENSE, NOTICE

    and writes dist\CS2Unified_L4D2-v<version>-<date>.zip plus a .sha256.

    The package is a deployment bundle, not a source release: it contains the
    compiled smx, configs, gamedata, the VPK and the deploy/uninstall scripts.
#>
[CmdletBinding()]
param(
    # Empty = read CS2U_VERSION from src\cs2unified.sp.  A hardcoded default
    # here silently produced "v1.0.0" packages after every version bump (the
    # 1.0.12 run did exactly that), so the source is the only default now.
    [string]$Version = '',
    [string]$CompilerPath,
    [string]$IncludePath,
    [switch]$SkipVerify,
    # Ship docs\evidence + docs\work too.  Off by default: those are raw captures
    # with SteamIDs / player names / absolute local paths (see docs\06 L32).
    [switch]$WithEvidence,
    # Ship HANDOVER.md too.  Off by default since 1.0.30 (review P1-14): it is a
    # 165 KB history file carrying 40 absolute paths, 20 IPv4 addresses and 4
    # references to local operational notes, and a server operator installing
    # the plugin has no use for it.  A private hand-off can still ask for it.
    [switch]$WithHandover
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$DistRoot    = Join-Path $ProjectRoot 'dist'

if (-not $Version) {
    $entry = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'src\cs2unified.sp')
    if ($entry -match '#define\s+CS2U_VERSION\s+"([^"]+)"') { $Version = $Matches[1] }
    if (-not $Version) { throw 'CS2U_VERSION not found in src/cs2unified.sp' }
}

$Stamp       = Get-Date -Format 'yyyyMMdd'
$Name        = "CS2Unified_L4D2-v$Version-$Stamp"
$Stage       = Join-Path $DistRoot $Name
$Zip         = Join-Path $DistRoot ("{0}.zip" -f $Name)

if (-not $SkipVerify) {
    $vargs = @{}
    if ($CompilerPath) { $vargs.CompilerPath = $CompilerPath }
    if ($IncludePath)  { $vargs.IncludePath  = $IncludePath }
    & (Join-Path $PSScriptRoot 'verify.ps1') @vargs
    if ($LASTEXITCODE -ne 0) { throw 'verify.ps1 failed; package not built' }
}

$smx = Join-Path $ProjectRoot 'build\cs2unified.smx'
if (-not (Test-Path $smx)) { throw 'build/cs2unified.smx missing; run tools/build.ps1' }
$smxMv = Join-Path $ProjectRoot 'build\cs2movement.smx'
if (-not (Test-Path $smxMv)) { throw 'build/cs2movement.smx missing; run tools/build.ps1 (stage C ships two plugins)' }
# docs\54 stage D: three plugins ship together.  They must be installed as a set:
# cs2unified.smx no longer contains the feel sources, so a two-plugin release
# would take the feel layer down whole.
$smxFeel = Join-Path $ProjectRoot 'build\cs2feel.smx'
if (-not (Test-Path $smxFeel)) { throw 'build/cs2feel.smx missing; run tools/build.ps1 (stage D ships three plugins)' }

if (Test-Path $Stage) { Remove-Item -LiteralPath $Stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

# ---- staged server tree (manual install) ---------------------------------
$L = Join-Path $Stage 'left4dead2'
$sm = Join-Path $L 'addons\sourcemod'
New-Item -ItemType Directory -Force -Path (Join-Path $sm 'plugins'), (Join-Path $sm 'gamedata'),
    (Join-Path $sm 'configs\cs2feel'), (Join-Path $sm 'configs\cs2unified'),
    (Join-Path $L 'cfg\sourcemod'), (Join-Path $L 'addons') | Out-Null

Copy-Item $smx (Join-Path $sm 'plugins\cs2unified.smx') -Force
# 1.0.42 (stage C): the movement engine ships as its own plugin.
Copy-Item $smxMv (Join-Path $sm 'plugins\cs2movement.smx') -Force
# 1.0.42 (stage D): the feel engine ships as its own plugin.
Copy-Item $smxFeel (Join-Path $sm 'plugins\cs2feel.smx') -Force
Copy-Item (Join-Path $ProjectRoot 'gamedata\*.txt') (Join-Path $sm 'gamedata') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2feel\*') (Join-Path $sm 'configs\cs2feel') -Recurse -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2movement_weapons.cfg') (Join-Path $sm 'configs') -Force
# 1.0.23: deploy.ps1 learned this in 1.0.21 (a fresh bed logged 'CS16-WEAPONS
# absent' and silently fell back to the engine cap), but the ready-to-copy
# server tree kept omitting it -- so a MANUAL install still had no cs1.6 weapon
# table while the documented feature was on by default.
Copy-Item (Join-Path $ProjectRoot 'configs\cs16movement_weapons.cfg') (Join-Path $sm 'configs') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2unified\cs2unified.cfg') (Join-Path $sm 'configs\cs2unified') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg') (Join-Path $sm 'configs\cs2unified') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2unified\cs16_pure.cfg') (Join-Path $sm 'configs\cs2unified') -Force
Copy-Item (Join-Path $ProjectRoot 'configs\cs2movement.cfg') (Join-Path $L 'cfg\sourcemod\cs2movement.cfg') -Force
Copy-Item (Join-Path $ProjectRoot 'addon\cs2feel_r2_plugin.vpk') (Join-Path $L 'addons') -Force

# ---- deploy-script layout ------------------------------------------------
foreach ($dir in 'configs', 'gamedata', 'addon', 'client') {
    Copy-Item (Join-Path $ProjectRoot $dir) (Join-Path $Stage $dir) -Recurse -Force
}
# build\ is NOT copied wholesale (review P1-14).  tools\deploy.ps1 reads exactly one
# file from it -- build\cs2unified.smx -- while the directory also holds verify.count
# and whatever a local run happened to leave there.  A release bundle should carry the
# artifact it needs, not a snapshot of the author's scratch directory.
New-Item -ItemType Directory -Force -Path (Join-Path $Stage 'build') | Out-Null
Copy-Item $smx (Join-Path $Stage 'build\cs2unified.smx') -Force
Copy-Item $smxMv (Join-Path $Stage 'build\cs2movement.smx') -Force
Copy-Item $smxFeel (Join-Path $Stage 'build\cs2feel.smx') -Force
New-Item -ItemType Directory -Force -Path (Join-Path $Stage 'tools') | Out-Null
foreach ($tool in 'deploy.ps1', 'uninstall.ps1', 'gen_menu_auth.ps1') {
    Copy-Item (Join-Path $ProjectRoot "tools\$tool") (Join-Path $Stage "tools\$tool") -Force
}

# ---- docs / license ------------------------------------------------------
#
# docs\evidence and docs\work are NOT shipped by default (1.0.23).  They are raw
# measurement captures: console.log files carrying SteamIDs, player names and
# this machine's absolute paths, which is exactly what the dual-repo rule says
# must never leave the private tree (docs\10).  Before this, the only thing
# keeping them out of a release was the operator remembering limitation L32.
# They are still one switch away for a private hand-off.
Copy-Item (Join-Path $ProjectRoot 'docs') (Join-Path $Stage 'docs') -Recurse -Force
if (-not $WithEvidence) {
    foreach ($private in 'evidence', 'work') {
        $p = Join-Path $Stage "docs\$private"
        if (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Recurse -Force
            Write-Host ("PACKAGE excluded docs\{0} (raw captures; -WithEvidence to include)" -f $private)
        }
    }
}
foreach ($f in 'README.md', 'README.en.md', 'LICENSE', 'NOTICE') {
    Copy-Item (Join-Path $ProjectRoot $f) (Join-Path $Stage $f) -Force
}
# HANDOVER.md is excluded unless -WithHandover (review P1-14): 165 KB of build history
# with 40 absolute paths, 20 IPv4 addresses and 4 mentions of the rcon password file.
# It was the single largest sensitive surface in the bundle, and no operator needs it.
if ($WithHandover) {
    Copy-Item (Join-Path $ProjectRoot 'HANDOVER.md') (Join-Path $Stage 'HANDOVER.md') -Force
    Write-Host "PACKAGE included HANDOVER.md (-WithHandover; private development notes)"
}
else {
    Write-Host "PACKAGE excluded HANDOVER.md (build history with absolute paths; -WithHandover to include)"
}

$install = Get-Content (Join-Path $PSScriptRoot 'INSTALL_TEMPLATE.md') -Raw -Encoding UTF8
$install = $install.Replace('@VERSION@', $Version)
[IO.File]::WriteAllText((Join-Path $Stage 'INSTALL.md'), $install, (New-Object System.Text.UTF8Encoding($false)))

New-Item -ItemType Directory -Force -Path $DistRoot | Out-Null
if (Test-Path $Zip) { Remove-Item $Zip -Force }
Compress-Archive -Path (Join-Path $Stage '*') -DestinationPath $Zip -Force

$zipHash = (Get-FileHash $Zip -Algorithm SHA256).Hash
Set-Content -Path ("{0}.sha256" -f $Zip) -Value ("{0}  {1}" -f $zipHash, (Split-Path -Leaf $Zip)) -Encoding ASCII

# ---------------------------------------------------------------------------
# Release metadata (docs/41 P0-3).  The sidecar proves the zip did not change;
# it says nothing about WHICH source produced it -- and 1.0.27 shipped twice with
# different behaviour because of exactly that gap.  Record the commit and the smx
# hash next to the zip; doclint then refuses a package whose source has moved.
# ---------------------------------------------------------------------------
$builtCommit = ''
try { $builtCommit = ([string](& git -C $ProjectRoot rev-parse HEAD 2>$null)).Trim() } catch { }
$builtDirty = $false
try {
    $porcelain = @(& git -C $ProjectRoot status --porcelain --untracked-files=no 2>$null)
    $builtDirty = ($porcelain.Count -gt 0)
} catch { }
$smxPath = Join-Path $ProjectRoot 'build\cs2unified.smx'
$smxHash = if (Test-Path $smxPath) { (Get-FileHash $smxPath -Algorithm SHA256).Hash } else { '' }
$smxMvPath = Join-Path $ProjectRoot 'build\cs2movement.smx'
$smxMvHash = if (Test-Path $smxMvPath) { (Get-FileHash $smxMvPath -Algorithm SHA256).Hash } else { '' }
$smxFeelPath = Join-Path $ProjectRoot 'build\cs2feel.smx'
$smxFeelHash = if (Test-Path $smxFeelPath) { (Get-FileHash $smxFeelPath -Algorithm SHA256).Hash } else { '' }

# Upstream pins (review P1-15).  The package is "upstream + rename table + patches",
# so WHICH upstream is a property of the artifact -- without it, "1.0.27 shipped twice
# with different behaviour" can happen again through the upstream side instead of this
# one.  Recorded when the sibling checkouts exist and are git repos; a machine without
# them simply omits the keys, and doclint only checks the shape of what is present.
$upstream = [ordered]@{}
foreach ($pair in @(@('feel', 'CS2FeelVScript_L4D2'), @('movement', 'CS2Movement_L4D2.public'), @('tools', 'CS2Feel_L4D2'))) {
    $upDir = Join-Path (Split-Path -Parent $ProjectRoot) $pair[1]
    if (-not (Test-Path -LiteralPath (Join-Path $upDir '.git'))) { continue }
    $upCommit = ''
    try { $upCommit = ([string](& git -C $upDir rev-parse HEAD 2>$null)).Trim() } catch { }
    if ($upCommit) { $upstream[$pair[0]] = $upCommit }
}

# Sensitive-pattern census (review P1-14).  The exclusion list above is a decision;
# this is the measurement behind it.  Counting instead of failing keeps the release
# flow usable (docs legitimately quote the author's paths) while making the remaining
# surface a number an operator can see and act on.
$sensPatterns = [ordered]@{
    drive_path = '[A-Za-z]:\\'
    ipv4       = '\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b'
}
$sens = [ordered]@{}
foreach ($k in $sensPatterns.Keys) { $sens[$k] = 0 }
foreach ($f in (Get-ChildItem $Stage -Recurse -File | Where-Object { $_.Length -lt 2MB -and $_.Extension -match '^\.(md|txt|cfg|ps1|json|ini|sp|inc)$' })) {
    $txt = Get-Content -Raw -LiteralPath $f.FullName -ErrorAction SilentlyContinue
    if (-not $txt) { continue }
    foreach ($k in $sensPatterns.Keys) { $sens[$k] += ([regex]::Matches($txt, $sensPatterns[$k])).Count }
}

$metaPath = ("{0}.meta.json" -f $Zip)
$meta = [ordered]@{
    schema            = 'pkgmeta.v2'
    version           = $Version
    built_from_commit = $builtCommit
    built_dirty       = $builtDirty
    smx_sha256        = $smxHash
    smx_movement_sha256 = $smxMvHash
    smx_feel_sha256     = $smxFeelHash
    zip_sha256        = $zipHash
    built_at          = (Get-Date).ToString('s')
    upstream          = $upstream
    sensitive_hits    = $sens
}
($meta | ConvertTo-Json -Depth 5) | Set-Content -Path $metaPath -Encoding UTF8
Write-Host ("PACKAGE meta={0} commit={1} dirty={2}" -f (Split-Path -Leaf $metaPath), $builtCommit, $builtDirty)
if ($upstream.Count -gt 0) {
    Write-Host ("PACKAGE upstream={0}" -f (($upstream.Keys | ForEach-Object { "$_=$($upstream[$_].Substring(0, [Math]::Min(8, $upstream[$_].Length)))" }) -join ' '))
}
else {
    Write-Host "PACKAGE upstream=none (sibling checkouts not present)"
}
Write-Host ("PACKAGE sensitive drive_path={0} ipv4={1} rcon_ref={2}" -f $sens['drive_path'], $sens['ipv4'], $sens['rcon_ref'])
Write-Host ("PACKAGE smx_sha256={0}" -f $smxHash)

$count = (Get-ChildItem $Stage -Recurse -File | Measure-Object).Count
Write-Host ("PACKAGE {0}" -f $Zip)
Write-Host ("PACKAGE files={0} zip_bytes={1}" -f $count, (Get-Item $Zip).Length)
Write-Host ("PACKAGE sha256={0}" -f $zipHash)
