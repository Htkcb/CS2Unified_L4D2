<#
.SYNOPSIS
    Scan the public working tree for credentials, private hosts and machine paths.

.DESCRIPTION
    Dependency-free hygiene gate for the public repository. It walks text files
    while excluding VCS metadata, generated output and binary artifacts, then
    matches high-signal patterns. Example placeholders such as <DS_HOST>,
    <CLIENT_DIR>, $env:CS2U_RCON_PASSWORD, STEAM_1:0:xxxxxx and 127.0.0.1 are
    deliberately not matched.

    Use -ZipPath <archive.zip> to scan text members inside a release archive
    instead of the working tree. Archive paths are reported as entry:line.

    Exit 0 = clean, exit 1 = findings, exit 2 = scanner failure.
    The scanner itself is excluded from the walk so its rule table is not a hit.
#>
[CmdletBinding()]
param(
    [string]$Root = '',
    [string]$ZipPath = ''
)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$Root = (Resolve-Path -LiteralPath $Root).Path

$rules = [ordered]@{
    'private-key'      = '-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----'
    'aws-access-key'   = '\bAKIA[0-9A-Z]{16}\b'
    'github-token'     = '\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\b|\bgithub_pat_[A-Za-z0-9_]{40,}\b'
    'openai-style-key' = '\bsk-[A-Za-z0-9_-]{20,}\b'
    'steamid'          = '\bSTEAM_[0-9]:[0-9]:[0-9]{5,}\b'
    'private-ipv4'     = '\b(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b'
    'windows-drive'    = '(?<![A-Za-z0-9])[A-Za-z]:\\(?:[^\\\r\n"''`]+\\)+[^\\\r\n"''`]*'
    'email'            = '\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b'
    'credential-url'   = 'https?://[^/\s:@]+:[^/\s@]+@'
    'rcon-literal'     = '(?i)rcon_password[ \t]+"(?!\$|<)[^"\r\n]{3,}"'
    'secret-literal'   = '(?i)(?:api[_-]?key|secret|token|password)[ \t]*[:=][ \t]*["''][A-Za-z0-9_\-]{16,}["'']'
    'db-secret'        = '(?i)(?:Password|Pwd)[ \t]*=[ \t]*(?!\$|<|%|\[)[^;\s"''\$]{6,}'
}

$textExt = @('.md','.txt','.ps1','.psm1','.sp','.inc','.cfg','.json','.yml','.yaml','.ini','.c','.h','.py','.cmd','.bat','.xml','.gitignore','.gitattributes','.license')
$skipDirs = @('.git','build','dist','_backup','node_modules','tests\results')
$self = (Join-Path $PSScriptRoot 'scan_sensitive.ps1')

$files = Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Where-Object {
    $p = $_.FullName
    if ($p -ieq $self) { return $false }
    $rel = $p.Substring($Root.Length + 1)
    foreach ($d in $skipDirs) { if ($rel -like ($d + '\*') -or $rel -like $d) { return $false } }
    if ($_.Extension) { $textExt -contains $_.Extension.ToLowerInvariant() } else { $_.Name -in @('.gitignore','.gitattributes') }
}
$compiled = @{}
foreach ($k in $rules.Keys) { $compiled[$k] = [regex]::new($rules[$k], [System.Text.RegularExpressions.RegexOptions]::IgnoreCase) }

if ($ZipPath) {
    $resolvedZip = (Resolve-Path -LiteralPath $ZipPath).Path
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($resolvedZip)
    $zipHits = New-Object System.Collections.Generic.List[string]
    $zipScanned = 0
    try {
        foreach ($entry in $zip.Entries) {
            if (-not $entry.Name) { continue }
            $ext = [System.IO.Path]::GetExtension($entry.Name).ToLowerInvariant()
            if ($textExt -notcontains $ext) { continue }
            $reader = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::UTF8, $true)
            try { $text = $reader.ReadToEnd() } finally { $reader.Dispose() }
            $zipScanned++
            $lines = $text -split "`r?`n"
            for ($i = 0; $i -lt $lines.Count; $i++) {
                foreach ($k in $rules.Keys) {
                    if ($compiled[$k].IsMatch($lines[$i])) {
                        $zipHits.Add(("{0}:{1}: {2}" -f $entry.FullName, ($i + 1), $k))
                        break
                    }
                }
            }
        }
    }
    finally { $zip.Dispose() }
    if ($zipHits.Count -gt 0) {
        Write-Host ("SENSITIVE-SCAN ZIP FAIL ({0} finding(s) in {1} text members):" -f $zipHits.Count, $zipScanned) -ForegroundColor Red
        $zipHits | Select-Object -First 80 | ForEach-Object { Write-Host ("  {0}" -f $_) -ForegroundColor Red }
        if ($zipHits.Count -gt 80) { Write-Host ("  ... {0} more" -f ($zipHits.Count - 80)) }
        exit 1
    }
    Write-Host ("SENSITIVE-SCAN ZIP PASS ({0} text members, {1} rules, archive {2})" -f $zipScanned, $rules.Count, (Split-Path -Leaf $resolvedZip))
    exit 0
}

$hits = New-Object System.Collections.Generic.List[string]
$scanned = 0
foreach ($f in $files) {
    $text = [System.IO.File]::ReadAllText($f.FullName)
    $scanned++
    $rel = $f.FullName.Substring($Root.Length + 1)
    $lines = $text -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        foreach ($k in $rules.Keys) {
            if ($compiled[$k].IsMatch($lines[$i])) {
                # Print only the location and rule; do not echo the matched value.
                $hits.Add(("{0}:{1}: {2}" -f $rel, ($i + 1), $k))
                break
            }
        }
    }
}
if ($hits.Count -gt 0) {
    Write-Host ("SENSITIVE-SCAN FAIL ({0} finding(s) in {1} text files):" -f $hits.Count, $scanned) -ForegroundColor Red
    $hits | Select-Object -First 80 | ForEach-Object { Write-Host ("  {0}" -f $_) -ForegroundColor Red }
    if ($hits.Count -gt 80) { Write-Host ("  ... {0} more" -f ($hits.Count - 80)) }
    exit 1
}
Write-Host ("SENSITIVE-SCAN PASS ({0} text files, {1} rules; binary artifacts excluded and reviewed separately)" -f $scanned, $rules.Count)
exit 0
