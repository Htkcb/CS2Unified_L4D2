<#
.SYNOPSIS
    Public static CI: sensitive-data scan + compile + static acceptance.

.DESCRIPTION
    This public gate needs only Windows PowerShell 5.1, a SourceMod 1.12
    compiler and this repository. It runs the hygiene scanner and tools\verify.ps1
    (which compiles cs2unified.smx, cs2movement.smx and cs2feel.smx, then checks
    the split-plugin contracts), plus the player-release build gate (spcomp -E
    and the removed-instrumentation scan).

    Runtime server tests are intentionally separate: they require an L4D2
    dedicated server and are documented in docs\03_验证与运行.md. No private
    server address, directory or RCON secret is committed here.

.PARAMETER CompilerPath
    Path to SourceMod 1.12 spcomp.exe. Optional if CS2U_SPCOMP, the sibling
    Left 4 Dead 2 layout or PATH provides it.
#>
[CmdletBinding()]
param(
    [string]$CompilerPath,
    [string]$IncludePath,
    [switch]$SkipScan
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot

function Quote-Arg([string]$s) {
    if ($s -match '[\s"]') { return '"' + ($s -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"' }
    return $s
}

function Invoke-Captured([string]$file, [string[]]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $file
    $psi.Arguments = (($arguments | ForEach-Object { Quote-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()
    # Drain both pipes concurrently; a full stderr pipe deadlocks WaitForExit.
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    [pscustomobject]@{ exit = $p.ExitCode; stdout = $outTask.Result; stderr = $errTask.Result }
}

$ok = $true
if (-not $SkipScan) {
    Write-Host '== sensitive-data scan =='
    $scan = Invoke-Captured 'powershell.exe' @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $repo 'tools\scan_sensitive.ps1'))
    Write-Host $scan.stdout.TrimEnd()
    if ($scan.stderr.Trim()) { Write-Host $scan.stderr.TrimEnd() }
    if ($scan.exit -ne 0) { $ok = $false }
}

Write-Host '== build + static verification =='
$vargs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $repo 'tools\verify.ps1'))
if ($CompilerPath) { $vargs += @('-CompilerPath', $CompilerPath) }
if ($IncludePath)  { $vargs += @('-IncludePath', $IncludePath) }
$v = Invoke-Captured 'powershell.exe' $vargs
Write-Host $v.stdout.TrimEnd()
if ($v.stderr.Trim()) { Write-Host $v.stderr.TrimEnd() }
if ($v.exit -ne 0) { $ok = $false }

if ($v.exit -eq 0) {
    Write-Host '== player release build gate =='
    $rargs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $repo 'tools\build_release.ps1'))
    if ($CompilerPath) { $rargs += @('-CompilerPath', $CompilerPath) }
    if ($IncludePath)  { $rargs += @('-IncludePath', $IncludePath) }
    $r = Invoke-Captured 'powershell.exe' $rargs
    Write-Host $r.stdout.TrimEnd()
    if ($r.stderr.Trim()) { Write-Host $r.stderr.TrimEnd() }
    if ($r.exit -ne 0) { $ok = $false }
}

if ($ok) {
    Write-Host 'CI PASS'
    exit 0
}
Write-Host 'CI FAIL' -ForegroundColor Red
exit 1
