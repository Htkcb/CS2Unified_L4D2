<#
.SYNOPSIS
    Build the three CS2Unified_L4D2 SourceMod plugins.

.DESCRIPTION
    Input : src/cs2unified.sp, src/cs2movement.sp, src/cs2feel.sp
    Output: build/cs2unified.smx, build/cs2movement.smx, build/cs2feel.smx

    The committed src/ tree is the public source snapshot; no sibling checkout
    is required. Compiler lookup order:
      1. -CompilerPath
      2. $env:CS2U_SPCOMP
      3. ..\Left 4 Dead 2\...\scripting\spcomp.exe (Steam-library layout)
      4. spcomp.exe on PATH

    Use a SourceMod 1.12 installation. The include directory defaults to the
    "include" folder next to spcomp.exe and can be overridden with -IncludePath.
#>
[CmdletBinding()]
param(
    [string]$CompilerPath,
    [string]$IncludePath,
    [switch]$StrictWarnings
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$BuildDir    = Join-Path $ProjectRoot 'build'

$compilerCandidates = @(
    $CompilerPath,
    $env:CS2U_SPCOMP,
    (Join-Path (Split-Path -Parent $ProjectRoot) 'Left 4 Dead 2\left4dead2\addons\sourcemod\scripting\spcomp.exe')
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }

if ($compilerCandidates.Count -eq 0) {
    $cmd = Get-Command spcomp.exe -ErrorAction SilentlyContinue
    if ($cmd) { $compilerCandidates = @($cmd.Source) }
}
if ($compilerCandidates.Count -eq 0) {
    throw 'spcomp.exe not found. Pass -CompilerPath, set CS2U_SPCOMP, or put spcomp.exe on PATH (SourceMod 1.12).'
}
$spcomp = @($compilerCandidates)[0]

if (-not $IncludePath) {
    $IncludePath = Join-Path (Split-Path -Parent $spcomp) 'include'
}
if (-not (Test-Path (Join-Path $IncludePath 'sourcemod.inc'))) {
    throw "SourceMod include directory not found: $IncludePath"
}

New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null

# The three plugins ship as a set. Each target must compile on its own; the
# unified management plugin does not embed the engine halves.
$targets = @(
    @{ Name = 'cs2unified';  Source = (Join-Path $ProjectRoot 'src\cs2unified.sp') },
    @{ Name = 'cs2movement'; Source = (Join-Path $ProjectRoot 'src\cs2movement.sp') },
    @{ Name = 'cs2feel';     Source = (Join-Path $ProjectRoot 'src\cs2feel.sp') }
)

foreach ($t in $targets) {
    if (-not (Test-Path $t.Source)) { throw ("missing source: " + $t.Source) }
    $out = Join-Path $BuildDir ($t.Name + '.smx')
    if (Test-Path $out) { Remove-Item $out -Force }

    Write-Host ("BUILD spcomp={0}" -f $spcomp)
    Write-Host ("BUILD source={0}" -f $t.Source)

    $raw = & $spcomp -i $IncludePath -i (Join-Path $ProjectRoot 'src') $t.Source -o $out 2>&1
    $text = ($raw | Out-String)
    $text.Trim() | Write-Host

    $hasError   = $text -match 'error \d+:'
    $hasWarning = $text -match 'warning \d+:'
    if ($LASTEXITCODE -ne 0 -or $hasError) {
        throw ("compile failed (exit={0}) for {1}" -f $LASTEXITCODE, $t.Name)
    }
    if ($StrictWarnings -and $hasWarning) {
        throw ("compile produced warnings and -StrictWarnings is set ({0})" -f $t.Name)
    }

    $file = Get-Item $out
    $hash = (Get-FileHash $out -Algorithm SHA256).Hash
    Write-Host ("BUILD OK {0} {1} bytes sha256={2}" -f $t.Name, $file.Length, $hash)
}
