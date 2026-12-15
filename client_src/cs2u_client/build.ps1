# build.ps1 -- build cs2u_client.dll + cs2u_launch.exe (32-bit, external-loader install).
#
# Why Zig: the game is 32-bit PE. Zig ships
# a C compiler plus the mingw-w64 runtime for windows-gnu, so `-target
# x86-windows-gnu` produces a plain i686 DLL with no install step.
#
# ASCII only.

param(
    [string]$Zig = $env:CS2U_ZIG,
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrEmpty($OutDir)) { $OutDir = $here }

$src = Join-Path $here 'cs2u_client.c'
$launcherSrc = Join-Path $here 'cs2u_launch.c'
$dll = Join-Path $OutDir 'cs2u_client.dll'
$exe = Join-Path $OutDir 'cs2u_launch.exe'

if ([string]::IsNullOrWhiteSpace($Zig) -or -not (Test-Path $Zig)) { throw 'zig.exe not found. Pass -Zig or set CS2U_ZIG (Zig 0.14.1).' }
if (-not (Test-Path $src)) { throw "source not found: $src" }

& $Zig cc -target x86-windows-gnu -O2 -shared -Wall -Wextra `
    -fno-stack-protector -o $dll $src
if ($LASTEXITCODE -ne 0) { throw "compile failed ($LASTEXITCODE)" }

& $Zig cc -target x86-windows-gnu -O2 -Wall -Wextra -o $exe $launcherSrc
if ($LASTEXITCODE -ne 0) { throw "compile failed ($LASTEXITCODE)" }

foreach ($out in @($dll, $exe)) {
    $item = Get-Item $out
    $sha = (Get-FileHash $out -Algorithm SHA256).Hash
    "built  $out"
    "bytes  $($item.Length)"
    "sha256 $sha"
}
