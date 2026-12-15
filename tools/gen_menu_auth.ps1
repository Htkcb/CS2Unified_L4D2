# Generate the auth section of menu.cfg from a SourceMod admins_simple.ini.
#
# Why a generator instead of reading admins_simple.ini at runtime:
#   the plugin must have ONE authority at runtime. Reading two admin files
#   would let them drift and make AUTH-CONFLICT impossible to explain. Run
#   this once after editing the SteamID list; the plugin then only reads
#   menu.cfg.
param(
    [string]$AdminIni = '',
    [string]$Template = (Join-Path (Split-Path -Parent $PSScriptRoot) 'configs\cs2unified\menu.cfg'),
    [string]$Out,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
if (-not $AdminIni) { $AdminIni = $env:CS2U_ADMIN_INI }
if (-not $AdminIni) { throw 'AdminIni is required: pass -AdminIni or set CS2U_ADMIN_INI.' }
if (-not $Out) {
    $Out = Join-Path (Split-Path -Parent $PSScriptRoot) 'configs\cs2unified\menu.cfg'
}
if (-not (Test-Path $AdminIni)) { throw "admins ini not found: $AdminIni" }
if (-not (Test-Path $Template)) { throw "menu template not found: $Template" }

$steamIds = New-Object System.Collections.Generic.List[string]
foreach ($line in Get-Content -LiteralPath $AdminIni) {
    $t = $line.Trim()
    if ($t -eq '' -or $t.StartsWith('//')) { continue }
    if ($t -notmatch '^\s*"([^"]+)"\s+"([^"]*)"') { continue }
    $identity = $Matches[1]
    $flags = $Matches[2]
    if ($identity -notmatch '^STEAM_[0-9]:[0-9]:[0-9]+$') { continue }

    # admins_simple.ini flag strings may carry "immunity:flags" (e.g. 99:z).
    $tier = if ($flags -match '(^|:)z($|:)') { 'root' } else { 'admin' }
    $steamIds.Add(('            "{0}" "{1} {2}"' -f $steamIds.Count, $identity, $tier)) | Out-Null
}

if ($steamIds.Count -eq 0) { throw "no SteamID entries found in $AdminIni" }

$auth = New-Object System.Text.StringBuilder
[void]$auth.AppendLine('')
[void]$auth.AppendLine('	"auth"')
[void]$auth.AppendLine('	{')
[void]$auth.AppendLine('		"priority" "steamid"')
[void]$auth.AppendLine('		"steamids"')
[void]$auth.AppendLine('		{')
foreach ($line in $steamIds) { [void]$auth.AppendLine($line) }
[void]$auth.AppendLine('		}')
[void]$auth.AppendLine('		"groups"')
[void]$auth.AppendLine('		{')
[void]$auth.AppendLine('			"0" "Full Admins root"')
[void]$auth.AppendLine('		}')
[void]$auth.AppendLine('	}')

$text = Get-Content -LiteralPath $Template -Raw

# 1.0.23: the generator used to append unconditionally, so running it a second
# time produced TWO "auth" sections.  menu.cfg stayed parseable (KeyValues keeps
# both) but the loader only reads the first, so the file quietly stopped matching
# what this tool printed -- and it grew on every run.  Remove an existing block
# first: walk from its opening brace to the matching closer, then cut exactly
# that span (the root's own closing brace lives AFTER it, so it must survive).
#
# Anchored on a NON-comment line on purpose: the shipped menu.cfg documents the
# section as `// "auth" { ... }`, and a plain LastIndexOf('"auth"') would match
# that comment, cut the template in the middle and lose the root brace.
$authMatch = [regex]::Match($text, '(?m)^[ \t]*"auth"[ \t]*\r?$')
if ($authMatch.Success) {
    $authAt = $authMatch.Index
    $open = $text.IndexOf('{', $authAt)
    if ($open -lt 0) { throw "auth section found but no block after it: $Template" }

    $depth = 0
    $close = -1
    for ($i = $open; $i -lt $text.Length; $i++) {
        if ($text[$i] -eq '{') { $depth++ }
        elseif ($text[$i] -eq '}') {
            $depth--
            if ($depth -eq 0) { $close = $i; break }
        }
    }
    if ($close -lt 0) { throw "auth block is not closed: $Template" }

    # Cut exactly [auth .. matching closer].  Walk back over the blank line and
    # the block's own indentation too, otherwise the tab that preceded "auth"
    # survives as a whitespace-only line and the file is not byte-stable.
    $cutFrom = $authAt
    while ($cutFrom -gt 0) {
        $c = $text[$cutFrom - 1]
        if ($c -eq "`n" -or $c -eq "`r" -or $c -eq "`t" -or $c -eq ' ') { $cutFrom-- } else { break }
    }
    $text = $text.Substring(0, $cutFrom) + $text.Substring($close + 1)
    Write-Host 'REPLACE existing auth section'
}

$idx = $text.LastIndexOf('}')
if ($idx -lt 0) { throw "template has no closing brace: $Template" }
# Match the template's newline style instead of inheriting AppendLine's CRLF:
# the shipped menu.cfg is LF, and mixing the two made the output non-reproducible
# (a re-run changed 3 bytes of EOL, not content).
$nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
$result = $text.Substring(0, $idx) + $auth.ToString().Replace("`r`n", $nl) + "}" + $nl

if ($DryRun) {
    Write-Host ("DRYRUN {0} steamids={1}" -f $Out, $steamIds.Count)
    Write-Output $result
    return
}

$dir = Split-Path -Parent $Out
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[System.IO.File]::WriteAllText($Out, $result, [System.Text.UTF8Encoding]::new($false))
Write-Host ("WROTE {0} steamids={1}" -f $Out, $steamIds.Count)
