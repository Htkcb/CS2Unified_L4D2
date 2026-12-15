#requires -Version 5.1
<#
.SYNOPSIS
    Render the package-boundary contract into the *.inc fragments the sources include.

.DESCRIPTION
    docs\54 stage 3 left this generator deferred on purpose: with ONE link file the
    three hand-written copies (native declaration / MarkNativeAsOptional mark /
    CreateNative call) were held together by three verify gates, and a generator
    would only have added a build step. Stage D added the second link (cs2feel) and
    the same 32 names are now written by hand in five places. This tool collapses
    that to one table (tools\link_contract.json) rendered into five fragments:

        cs2u_engine_link_natives.inc    native declarations      <- cs2u_engine_link.sp
        cs2u_feel_link_natives.inc      native declarations      <- cs2u_feel_link.sp
        cs2u_link_marks.inc             MarkNativeAsOptional     <- cs2unified.sp
        cs2movement_link_register.inc   CreateNative             <- cs2movement.sp
        cs2feel_link_register.inc       CreateNative             <- cs2feel.sp

    The wrapper bodies stay hand-written: their fallbacks are per-native judgements
    (-1 vs 0 vs Plugin_Continue vs an empty string), and generating those would move
    the reasoning out of the file that explains it.

.PARAMETER Check
    Write nothing. Render in memory, compare with what is on disk, and exit 1 with a
    per-file drift list if anything differs. tools\verify.ps1 runs this on every gate
    run, so a hand edit to a generated fragment is a red gate and not a silent drift.

.EXAMPLE
    tools\gen_engine_link.ps1            # rewrite the five fragments
    tools\gen_engine_link.ps1 -Check     # LINK-CONTRACT-OK n fragments, or exit 1
#>
[CmdletBinding()]
param(
    [switch]$Check
)

$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent $PSScriptRoot
if (-not $ProjectRoot) { $ProjectRoot = Split-Path -Parent (Resolve-Path $PSCommandPath) }
$SrcDir   = Join-Path $ProjectRoot 'src'
$TablePath = Join-Path $PSScriptRoot 'link_contract.json'

if (-not (Test-Path $TablePath)) { throw "link contract table missing: $TablePath" }
$table = Get-Content -Raw -Encoding UTF8 $TablePath | ConvertFrom-Json
if ($table.schema -ne 'linkcontract.v1') { throw "unsupported contract schema: $($table.schema)" }

# ---------------------------------------------------------------------------
# Rendering. One rule, applied to every entry, so the fragments stay identical in
# shape no matter which package grew a native.
# ---------------------------------------------------------------------------

function Get-Header {
    param([string]$What, [string]$HostFile)

    # No `#endinput`: these fragments are included INSIDE a function body (the two
    # register fragments) as well as at file scope (the two declaration fragments),
    # and #endinput would truncate whichever host pulled them in.
    $lines = @(
        '/* GENERATED FILE -- do not edit.',
        ' * Source: tools\link_contract.json   Renderer: tools\gen_engine_link.ps1',
        " * Purpose: $What",
        " * Included by: $HostFile",
        ' *',
        ' * docs\54 stage 3: the declaration, the optional mark and the CreateNative call',
        ' * were three hand-written copies of the same 32 names. Verify fails when this',
        ' * file disagrees with the table (tools\verify.ps1, generated-contract gate). */'
    )
    return ($lines -join "`r`n")
}

function Format-NativeDecl {
    param($Native)

    $parms = @($Native.args)
    $head  = "native $($Native.type) $($Native.name)("
    if ($parms.Count -eq 0) { return "$head);" }

    $indent = ' ' * $head.Length
    $out    = New-Object System.Collections.Generic.List[string]
    $cur    = $head
    for ($i = 0; $i -lt $parms.Count; $i++) {
        $glue = if ($i -eq 0) { '' } else { ' ' }
        $tail = if ($i -eq $parms.Count - 1) { ');' } else { ',' }
        $piece = "$glue$($parms[$i])$tail"
        if ($cur.Length + $piece.Length -gt 90 -and $cur -ne $head) {
            $out.Add($cur)
            $cur = $indent + $parms[$i] + $tail
        }
        else {
            $cur += $piece
        }
    }
    $out.Add($cur)
    return ($out -join "`r`n")
}

function Render-NativeFragment {
    param($Package)

    $body = New-Object System.Collections.Generic.List[string]
    $body.Add("#if !defined $($Package.link.guard)")
    $body.Add("#define $($Package.link.guard)")
    $body.Add('')
    $body.Add("/* $($Package.library): the members the management layer calls. Names match")
    $body.Add(" * $($Package.register.host)'s CreateNative calls exactly -- both halves are")
    $body.Add(' * rendered from the same table row, so a rename cannot reach one without the other. */')
    foreach ($n in $Package.natives) {
        $body.Add((Format-NativeDecl -Native $n))
    }
    $body.Add('')
    $body.Add('#endif')

    $head = Get-Header -What "the native declarations of the $($Package.library) package" -HostFile $Package.link.host
    return ($head + "`r`n`r`n" + ($body -join "`r`n") + "`r`n")
}

function Render-RegisterFragment {
    param($Package)

    $entry  = @($Package.natives | Where-Object { $_.owner -ne 'module' })
    $module = @($Package.natives | Where-Object { $_.owner -eq 'module' })

    $body = New-Object System.Collections.Generic.List[string]
    # Same reason as the marks fragment: a function, because the host includes this
    # at file scope (SourcePawn forbids #include inside a function) and calls it
    # from AskPluginLoad2.
    $body.Add("#if !defined $($Package.register.guard)")
    $body.Add("#define $($Package.register.guard)")
    $body.Add('')
    $body.Add("void $($Package.register.function)()")
    $body.Add('{')
    foreach ($n in $entry) {
        $body.Add("    CreateNative(`"$($n.name)`", Native_$($n.name));")
    }
    if ($module.Count -gt 0) {
        $body.Add('')
        $body.Add('    /* Not rendered here on purpose -- the upstream module publishes these:')
        foreach ($n in $module) { $body.Add("     *   $($n.name)") }
        $body.Add('     * They stay in the contract so the three-way set is complete; a second')
        $body.Add('     * CreateNative for the same name would fail at load time. */')
    }
    $body.Add('}')
    $body.Add('')
    $body.Add('#endif')

    $head = Get-Header -What "the CreateNative calls that publish the $($Package.library) surface" -HostFile $Package.register.host
    return ($head + "`r`n`r`n" + ($body -join "`r`n") + "`r`n")
}

function Render-MarksFragment {
    param($table)

    $body = New-Object System.Collections.Generic.List[string]
    # A function, not bare statements: SourcePawn 1.12 rejects `#include` inside a
    # function body ("include statements are only allowed at the top-level scope"),
    # so the host includes this at file scope and calls the function from
    # AskPluginLoad2.  One line in the host either way.
    $body.Add("#if !defined $($table.marks.guard)")
    $body.Add("#define $($table.marks.guard)")
    $body.Add('')
    $body.Add("void $($table.marks.function)()")
    $body.Add('{')
    foreach ($pkg in $table.packages) {
        $body.Add("    /* $($pkg.library) */")
        foreach ($n in $pkg.natives) {
            $body.Add("    MarkNativeAsOptional(`"$($n.name)`");")
        }
        $body.Add('')
    }
    if ($body[$body.Count - 1] -eq '') { $body.RemoveAt($body.Count - 1) }
    $body.Add('}')
    $body.Add('')
    $body.Add('#endif')

    $head = Get-Header -What 'the optional marks that let the management layer load before any package exists' -HostFile $table.marks.host
    return ($head + "`r`n`r`n" + ($body -join "`r`n") + "`r`n")
}

# ---------------------------------------------------------------------------
# Render everything, then either write or compare.
# ---------------------------------------------------------------------------
$outputs = [ordered]@{}
foreach ($pkg in $table.packages) {
    $outputs[$pkg.link.generated]     = Render-NativeFragment   -Package $pkg
    $outputs[$pkg.register.generated] = Render-RegisterFragment -Package $pkg
}
$outputs[$table.marks.generated] = Render-MarksFragment -table $table

if ($Check) {
    $drift = @()
    foreach ($name in $outputs.Keys) {
        $path = Join-Path $SrcDir $name
        if (-not (Test-Path $path)) { $drift += "$name missing (run tools\gen_engine_link.ps1)"; continue }
        $disk = (Get-Content -Raw -Encoding UTF8 $path) -replace "`r`n", "`n"
        $want = $outputs[$name] -replace "`r`n", "`n"
        if ($disk -ne $want) { $drift += "$name differs from tools\link_contract.json" }
    }
    if ($drift.Count -gt 0) {
        Write-Host 'LINK-CONTRACT-DRIFT: src\ is not a faithful render of tools\link_contract.json:' -ForegroundColor Red
        $drift | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
        exit 1
    }
    Write-Host ("LINK-CONTRACT-OK {0} fragments match the table" -f $outputs.Count)
    exit 0
}

$changed = 0
foreach ($name in $outputs.Keys) {
    $path = Join-Path $SrcDir $name
    $old = if (Test-Path $path) { Get-Content -Raw -Encoding UTF8 $path } else { $null }
    if ($old -ne $outputs[$name]) {
        [System.IO.File]::WriteAllText($path, $outputs[$name], (New-Object System.Text.UTF8Encoding($false)))
        $changed++
    }
}
Write-Host ("LINK-CONTRACT-DONE {0} fragments rendered, {1} rewritten" -f $outputs.Count, $changed)
exit 0
