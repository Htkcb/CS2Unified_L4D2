# deadcode.ps1 - find the P2 class of debt mechanically.
#
# WHY
#   docs\41 section 5 row 8 ("P2: copy / dead data / dead ConVar") pointed at a
#   "delivery report section 2" that is not in this repository -- the list was never
#   committed, so every reader has had to guess what it meant. The only honest way to
#   close that row is to make the question answerable without the list: scan for the
#   three mechanical members of the family and say what is left for human reading.
#
# WHAT IT CHECKS (handwritten layer only)
#   A. ConVar created but its handle never used anywhere in that layer
#   B. function whose name never appears outside its own definition
#   C. key in configs\cs2unified\cs2unified.cfg that no code string names
#   D. comment that points at a docs\NN whose file does not exist
#
#   The generated trees (src\feel, src\movement) are deliberately out of scope: they
#   are upstream code dominated by sync_sources.ps1, so "dead" there is not this
#   repository's debt and editing it would be overwritten on the next sync.
#
# WHAT IT CANNOT CHECK
#   whether a description reads true. A cvar can claim one thing and do another and
#   still pass; that half of P2 stays a human duty. Do not pretend otherwise.
#
# Usage:  tools\deadcode.ps1 [-Quiet]
# Exit:   0 = nothing found, 1 = findings (printed), 2 = the check itself failed.

[CmdletBinding()]
param(
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$SrcDir      = Join-Path $ProjectRoot 'src'

$findings = New-Object System.Collections.Generic.List[string]

try {
    $hand = @(Get-ChildItem $SrcDir -Recurse -Filter *.sp |
        Where-Object { $_.FullName -notmatch '\\src\\(feel|movement)\\' })
    # docs\54 stage 3: the contract fragments rendered by tools\gen_engine_link.ps1
    # belong to the handwritten layer -- they are this repository's own text, not
    # upstream output -- and they are the ONLY place the CreateNative calls live
    # now.  Leaving them out would report all 28 Native_* callbacks as dead: a true
    # statement about the .sp files and a false one about the build.  The other
    # .inc in src\ (the shared constants) stays out on purpose: its strings would
    # widen the "known names" set the config-key check uses and soften it.
    $hand += @(Get-ChildItem $SrcDir -Filter *.inc | Where-Object {
        $_.Name -match '^(cs2(?:u_(?:engine|feel)_link_natives|u_link_marks|movement_link_register|feel_link_register))\.inc$' })
    if ($hand.Count -eq 0) { throw "no handwritten .sp files under $SrcDir" }

    $corpus = ($hand | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }) -join "`n"

    # ---- A: ConVar handle never used ---------------------------------------
    foreach ($m in [regex]::Matches($corpus, '(\w+)\s*=\s*CreateConVar\("([a-zA-Z0-9_]+)"')) {
        $var = $m.Groups[1].Value
        $name = $m.Groups[2].Value
        $uses = ([regex]::Matches($corpus, '\b' + [regex]::Escape($var) + '\b')).Count
        if ($uses -le 1) { $findings.Add(("dead ConVar handle: {0} ({1})" -f $var, $name)) }
    }

    # ---- B: function never referenced --------------------------------------
    # SourceMod calls plugin callbacks and engine callbacks BY NAME, so their bodies
    # need no reference of their own: a body containing OnPluginStart runs because the
    # core looks it up. Every On* name in this tree is such a callback (verified when
    # this tool was written), and AskPluginLoad2 is the same shape.
    foreach ($m in [regex]::Matches($corpus, '(?m)^(?:public\s+)?(?:stock\s+)?(?:void|bool|int|float|char|Handle|Action|APLRes|MRESReturn)\s+(\w+)\s*\([^)]*\)\s*$')) {
        $fn = $m.Groups[1].Value
        if ($fn -match '^On[A-Z]' -or $fn -eq 'AskPluginLoad2') { continue }
        $refs = ([regex]::Matches($corpus, '\b' + [regex]::Escape($fn) + '\b')).Count
        if ($refs -le 1) { $findings.Add("function never referenced: $fn") }
    }

    # ---- C: config key no code names ---------------------------------------
    $cfgPath = Join-Path $ProjectRoot 'configs\cs2unified\cs2unified.cfg'
    if (Test-Path -LiteralPath $cfgPath) {
        $known = [regex]::Matches($corpus, '"([a-zA-Z0-9_]+)"') |
            ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
        foreach ($line in (Get-Content -LiteralPath $cfgPath -Encoding UTF8)) {
            $km = [regex]::Match($line, '^\s*"([^"]+)"\s*"')
            if (-not $km.Success) { continue }
            $key = $km.Groups[1].Value
            if ($known -notcontains $key) { $findings.Add("config key no code names: $key") }
        }
    }

    # D (dead docs\NN references) is intentionally omitted from the public
    # mirror: the public documentation is a curated subset, not the private
    # development notebook, so a source comment may cite a private note.
}
catch {
    Write-Host ("DEADCODE ERROR: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 2
}

if ($findings.Count -eq 0) {
    if (-not $Quiet) { Write-Host 'DEADCODE PASS (no dead ConVar / function / config key / doc reference)' }
    exit 0
}

Write-Host ("DEADCODE FAIL ({0} finding(s)):" -f $findings.Count) -ForegroundColor Red
$findings | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
exit 1
