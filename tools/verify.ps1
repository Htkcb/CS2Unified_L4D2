<#
.SYNOPSIS
    Static acceptance for the public CS2Unified_L4D2 source snapshot: compile,
    symbol, interface, split-contract and hygiene invariants.

.DESCRIPTION
    This is the check that must pass before any deployment. It is intentionally
    static: it proves the committed snapshot and split plugin contract are
    coherent, not that the plugin behaves correctly in game. Runtime evidence lives in tests/ and docs/05.

    Exit code 0 = every check passed.
#>
[CmdletBinding()]
param(
    [string]$CompilerPath,
    [string]$IncludePath
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$SrcDir      = Join-Path $ProjectRoot 'src'
$failures    = New-Object System.Collections.Generic.List[string]
$checks      = 0

function Check([string]$name, [bool]$ok, [string]$detail = '') {
    $script:checks++
    if ($ok) {
        Write-Host ("PASS  {0}" -f $name)
    } else {
        Write-Host ("FAIL  {0} {1}" -f $name, $detail) -ForegroundColor Red
        $script:failures.Add($name)
    }
}

# ---- 1. public source snapshot completeness --------------------------------
# The public tree is the canonical source snapshot. Upstream regeneration is a
# maintainer-only private-repository operation, so the public gate checks the
# committed files and three entry points instead of requiring sibling checkouts.
$requiredEntries = @('src\cs2unified.sp', 'src\cs2movement.sp', 'src\cs2feel.sp',
                     'src\cs2movement_constants.inc', 'src\cs2feel_link_register.inc')
$missingEntries = @($requiredEntries | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ProjectRoot $_)) })
Check 'source snapshot: three entry points and split-contract includes are present' ($missingEntries.Count -eq 0) ($missingEntries -join ', ')

# ---- 2. clean compile -------------------------------------------------------
# D27 (docs\54): build.ps1 THROWS on a compile error or on -StrictWarnings, and
# ErrorActionPreference is Stop, so one warning used to kill the whole run before
# this line: the report ended in a PowerShell stack trace, `FAIL build` was never
# printed, and the remaining 269 checks were neither run nor named.  Catch it,
# record it as the same single check (so the count stays stable), and leave
# through the normal footer.
$buildArgs = @{}
if ($CompilerPath) { $buildArgs.CompilerPath = $CompilerPath }
if ($IncludePath)  { $buildArgs.IncludePath  = $IncludePath }
$buildOk = $true
$buildDetail = ''
try {
    & (Join-Path $PSScriptRoot 'build.ps1') @buildArgs -StrictWarnings
    if ($LASTEXITCODE -ne 0) { $buildOk = $false; $buildDetail = ("build.ps1 exit {0}" -f $LASTEXITCODE) }
} catch {
    $buildOk = $false
    $buildDetail = $_.Exception.Message
}
Check 'build: 0 errors / 0 warnings' $buildOk $buildDetail
if (-not $buildOk) {
    # Everything below parses src/ and reads the freshly built artifacts; running
    # it on a broken build produces noise, not evidence.  build\verify.count is
    # deliberately NOT rewritten here: it is "the count of the last full run", and
    # writing a partial number would make doclint compare claims against a run
    # that never happened.
    Write-Host ''
    Write-Host ("VERIFY FAIL ({0}/{1} checks failed): {2}" -f $failures.Count, $checks, ($failures -join '; ')) -ForegroundColor Red
    Write-Host 'build failed -- the remaining checks were not run (they need the artifacts).' -ForegroundColor Red
    exit 1
}

# cs2movement.sp and cs2feel.sp are the package entries (docs/53 stage A,
# docs\54 stage D).  Each carries its own Plugin myinfo and its own callbacks, so
# they are NOT part of the merged source set -- counting them there would make
# "exactly one myinfo" false for a reason that has nothing to do with the merged
# plugin.  Each gets its own check below instead of being silently ignored.
$pkgEntry  = Join-Path $SrcDir 'cs2movement.sp'
$feelEntry = Join-Path $SrcDir 'cs2feel.sp'
$allFiles  = Get-ChildItem $SrcDir -Recurse -Filter *.sp | Where-Object { $_.FullName -ne $pkgEntry -and $_.FullName -ne $feelEntry }
$allText   = ($allFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }) -join "`n"

# ---- 3. exactly one Plugin myinfo ------------------------------------------
$myinfo = [regex]::Matches($allText, 'public\s+Plugin\s+myinfo')
# Extended 2026-12-10 (docs/41 section 5, decision "A"): the merged plugin has one
# identity AND one dependency contract. DHooks is a hard dependency -- without it five
# syntax-2 natives never bind and SourceMod kills the load with an error that names the
# symptom, not the dependency. The entry must refuse first.
#
# REVISED the same night (docs/43 section 4, measured on the bed): a bare
# GetFeatureStatus tripped a FALSE NEGATIVE -- a server with DHooks 1.12 loaded
# (api 8, detours installing) answered non-available from AskPluginLoad2, so the gate
# refused a server that works. The header says why: GetFeatureStatus only means
# something when CanTestFeatures() is true, and at load time it need not be.
# The contract is now three-part: the extension must be loaded (LibraryExists), the
# feasibility of the test must be checked (CanTestFeatures), and only a test that is
# known to work AND says "unavailable" may refuse. Pinning all three keeps a future
# edit from silently restoring the false-negative form.
# This lives here instead of in a new check on purpose: same count, stronger meaning.
# 1.0.42 (stage C): TWO compilation units, each with exactly one identity, and
# no module file carrying one. The DHooks contract signals moved with the gate
# into the package entry and are pinned by the split gates below.
# $allText deliberately excludes the package entry (its own myinfo has its own
# gate), so the two identities are counted against their entries directly, and
# "elsewhere" scans everything that is NOT the package entry.
# Both entries are read inline: this gate sits before the entry-text variables
# exist (the file orders variables by first use, and myinfo is the first identity
# question asked). Reading twice is the price of the early position.
$unifiedRaw = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')
$pkgEntryTextRaw = Get-Content -Raw -Encoding UTF8 $pkgEntry
$othersMyinfo = @($allFiles | Where-Object {
    $_.FullName -ne (Join-Path $SrcDir 'cs2unified.sp') -and `
    (Get-Content -Raw -Encoding UTF8 $_.FullName) -match 'public\s+Plugin\s+myinfo'
} | ForEach-Object { $_.Name })
Check 'merge: one Plugin myinfo per entry, none elsewhere' `
    ((([regex]::Matches($unifiedRaw, 'public\s+Plugin\s+myinfo')).Count -eq 1) -and `
     (([regex]::Matches($pkgEntryTextRaw, 'public\s+Plugin\s+myinfo')).Count -eq 1) -and `
     ($othersMyinfo.Count -eq 0)) ("elsewhere: " + ($othersMyinfo -join ', '))

# ---- 4. upstream callbacks must not remain plugin callbacks ----------------
$callbackNames = 'OnPluginStart|OnPluginEnd|OnPlayerRunCmd|OnConfigsExecuted|OnPostThink|OnClientPutInServer|OnClientDisconnect|AskPluginLoad2|OnClientSayCommand'
$moduleFiles = @(Get-ChildItem (Join-Path $SrcDir 'feel') -Filter *.sp) + @(Get-ChildItem (Join-Path $SrcDir 'movement') -Filter *.sp)
$leftover = @()
foreach ($f in $moduleFiles) {
    $matches = [regex]::Matches((Get-Content -Raw -Encoding UTF8 $f.FullName),
        "(?m)^\s*public\s+[A-Za-z_][A-Za-z0-9_]*\s+($callbackNames)\s*\(")
    foreach ($m in $matches) { $leftover += "$($f.Name):$($m.Groups[1].Value)" }
}
Check 'merge: no duplicate plugin callbacks in modules' ($leftover.Count -eq 0) ($leftover -join ', ')

# ---- 5. managed cvar table ------------------------------------------------
$paramsText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_params.sp')
$managed = [regex]::Matches($paramsText, 'CS2U_ParamAdd\("([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
Check 'params: table non-empty' ($managed.Count -ge 10) "count=$($managed.Count)"
Check 'params: table below capacity' ($managed.Count -le 64) "count=$($managed.Count)"

$missingCvar = @()
foreach ($cv in $managed) {
    if ($allText -notmatch ('CreateConVar\("' + [regex]::Escape($cv) + '"')) { $missingCvar += $cv }
}
Check 'params: injury group present' ((@($managed | Where-Object { $_ -like 'cs2movement_injury_*' }).Count -eq 7) -and ($allText -match 'PARAM_GROUP_INJURY'))
Check 'params: every managed cvar is created by a module' ($missingCvar.Count -eq 0) ($missingCvar -join ', ')

$dupeCvar = $managed | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }
Check 'params: no duplicate managed cvar' ($dupeCvar.Count -eq 0) ($dupeCvar -join ', ')

# ---- 6. the preset container is gone (1.0.46, docs\56 phase 2b-2) ----------
# This block used to prove "every preset entry names a managed cvar" -- an
# invariant of a container that no longer exists.  Deleting it outright would
# leave the removal unpinned, and "presets removed" is exactly the kind of claim
# a later edit can quietly undo by reintroducing a second value table. So the
# gate now pins the ABSENCE in one place: no modes file, no container globals, no
# apply path, no preset: order keys, and no cs2u_preset cvar.
# Both presence and absence gates below must read CODE, not prose: the comments
# that explain what was removed naturally name the removed symbols, and a gate
# that a comment can turn red teaches the next editor to delete the explanation
# instead of the code.
$codeText = ($allText -replace '(?s)/\*.*?\*/', '' -replace '(?m)//[^\r\n]*', '')
$codeMenu = ($menuText -replace '(?s)/\*.*?\*/', '' -replace '(?m)//[^\r\n]*', '')
$modesFile = Join-Path $SrcDir 'cs2u_modes.sp'
$presetLeftovers = @()
foreach ($needle in 'g_iPresetCount', 'g_sPresetName', 'g_sPresetCvar', 'g_sPresetValue',
                    'g_iPresetEntries', 'g_sActivePreset', 'g_sSnapPreset', 'g_cvUPreset',
                    'CS2U_ModeApply', 'CS2U_ModeEntry', 'CS2U_ModesEnsure', 'CS2U_PushPreset',
                    'CS2U_ApplyPresetByIndex', 'CS2U_PresetClientHint') {
    if ($codeText -match [regex]::Escape($needle)) { $presetLeftovers += $needle }
}
Check 'presets: the container, its globals and its apply path are gone' `
    ((-not (Test-Path -LiteralPath $modesFile)) -and ($presetLeftovers.Count -eq 0)) `
    (($presetLeftovers -join ', ') + $(if (Test-Path -LiteralPath $modesFile) { ' cs2u_modes.sp still on disk' } else { '' }))

# ---- 7. duplicate CreateConVar across modules ------------------------------
$created = [regex]::Matches($allText, 'CreateConVar\("([^"]+)"') | ForEach-Object { $_.Groups[1].Value }
$dupeCreated = $created | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }
Check 'merge: no duplicate CreateConVar registration' ($dupeCreated.Count -eq 0) ($dupeCreated -join ', ')

# ---- 8. namespacing applied ------------------------------------------------
Check 'merge: feel enable global renamed' ($allText -match 'g_cvCS2FEnable' -and $allText -notmatch '\bg_cvEnable\b')
Check 'merge: movement enable global renamed' ($allText -match 'g_cvCS2MEnable')

# ---- 9. menu contract (v1.0.5: two-level, 7 contexts) ----------------------
$menuText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_menu.sp')
# 1.0.47 (docs\65): slot 1 serves the local-assists page now, so its handler is
# MenuHandler_Local.  The name follows the page, not the slot: 'Vanilla' outlived
# 'Presets' by one version precisely because the name was not re-checked.
foreach ($handler in 'MenuHandler_Root','MenuHandler_Local','MenuHandler_Feel','MenuHandler_Move','MenuHandler_Cs16','MenuHandler_Visual','MenuHandler_Status','MenuHandler_Config') {
    Check ("menu: {0} defined" -f $handler) ($menuText -match ('public int ' + $handler + '\('))
}
foreach ($gone in 'MenuHandler_Value','MenuHandler_Simple','MenuHandler_Diy','MenuHandler_Recoil','MenuHandler_BMode','MenuHandler_Camera') {
    Check ("menu: legacy {0} removed" -f $gone) ($menuText -notmatch ('public int ' + $gone + '\('))
}
# 1.0.38: cs16 became the eighth context (it was a group on the move page).  The
# contract is not "seven"; it is "one route per context, and no context without a
# route" -- a count mismatch in either direction means a page is unreachable.
# 1.0.47 (docs\65 section 3.2): still eight, and slot 1's route is "local" -- the
# count alone cannot tell a renamed route from a vanished one, so the route itself
# is pinned too.
Check 'menu: exactly eight dispatch contexts' (([regex]::Matches($menuText, 'StrEqual\(ctx, "')).Count -eq 8 -and $menuText -match 'StrEqual\(ctx, "local"\)' -and $menuText -match 'CS2U_CTX_CONFIG' -and $menuText -match 'CS2U_CTX_CS16')
Check 'menu: no third-level value page' ($menuText -notmatch 'CS2U_MenuParam\(' -and $menuText -notmatch '"v\.%d')
Check 'menu: inline parameter cycle row' ($menuText -match 'void CS2U_ApplyParamCycle' -and $menuText -match '"cyc:%d"')
# The panel clips bottom rows silently, so the row budget is MEASURED, not assumed:
# three ruler shapes (9 rows / 7+pager / 2-line title) exist to be screenshotted.
# Measured 2026-12-12 with the ruler: 1-line title + 9 rows + exit, and 2-line title +
# 7 rows + #8 + #9 + exit (12 rows) BOTH draw completely, so the old "the panel only
# fits 7.5 rows" reading came from a cropped screenshot. What actually varies is the
# FOOTER: the last page used to drop #9 and a single-page menu used #8 for "back".
# Measured on a live client: 9 items sent, 3/3 page (short rows) drew everything,
# 2/3 page (five rows of 99-108 bytes) stopped after row 6 and dropped the footer.
# So the budget is spent by row WIDTH. Pages are packed by that cost.
# "I clicked it and nothing happened" has two causes, both now pinned: the root page
# never routed its own act: row, and every act:*/cyc:*/* row carries a ":<page>"
# suffix that whole-string comparisons missed (RenderActRow).
Check 'menu: root routes its act row and every unrouted click is logged' `
    ($menuText -match '(?s)navCtx\[16\].{0,900}StrEqual\(parts\[0\], "act"\)') -and `
    ($menuText -match '(?s)StrEqual\(parts\[0\], "act"\).{0,300}CS2U_ActionMovementSource\(client\)') -and `
    ($menuText -match 'void CS2U_NoteUnhandled\(int client, const char\[\] ctx, const char\[\] info\)') -and `
    ($menuText -match 'MENU-UNHANDLED ctx=%s info=%s')
Check 'menu: act rows survive the ":page" suffix the emitter appends' `
    ($menuText -match 'void CS2U_RenderActRow\(const char\[\] rawId, int client') -and `
    ($menuText -match '(?s)ExplodeString\(rawId, ":", parts, 2.{0,200}strcopy\(id, sizeof\(id\), parts\[0\]\)')
Check 'menu: pages are packed by render cost, not by raw row count' `
    ($menuText -match '#define CS2U_LONG_ROW_BYTES 96') -and `
    ($menuText -match 'int CS2U_RowCost\(int row\)') -and `
    ($menuText -match 'spent \+ cost > CS2U_MENU_ROWS') -and `
    ($menuText -match '#define CS2U_PAGE_BUDGET_BYTES 470') -and `
    ($menuText -match 'spentBytes \+ bytes > CS2U_PAGE_BUDGET_BYTES') -and `
    ($menuText -match 'int CS2U_RowCols\(int row\)') -and `
    ($menuText -match 'return bytes - wide;') -and `
    ($menuText -match 'spentCols \+ cols > CS2U_PAGE_COLS_BUDGET') -and `
    ($menuText -match 'cols=%d wraps=%d') -and `
    ($menuText -match 'strlen\(g_sRowDisp\[row\]\) >= CS2U_LONG_ROW_BYTES') -and `
    ($menuText -match 'MENU-EMIT ctx=%s page=%d/%d rows=%d items=%d')
Check 'menu: the pager keeps fixed #8/#9 rows on every page' `
    ($menuText -match '(?s)if \(page \+ 1 < g_iPageCount\).{0,200}CS2U_NEXT_LABEL') -and `
    ($menuText -match '(?s)g_iPageCount\).{0,320}else.{0,320}m\.AddItem\("pad", CS2U_NEXT_LABEL, ITEMDRAW_DISABLED\)')
# 1.0.46 (docs\65 §7): two ways the panel spends a row it does not need, both pinned
# because both were measured on a live client on 2026-12-12 13:13 (cs1.6 switch off,
# the page showed 6 content rows + one blank pad row and DROPPED #9 -- 下一页 became
# unreachable, which reads exactly like "菜单显示不全"):
#   (a) blank padding rows up to CS2U_MENU_ROWS -- a row that carries nothing still
#       costs a line, and the first item to fall off the bottom is #9;
#   (b) a page counter on its OWN title line -- the panel fits 11 lines total
#       (docs\64 ruler C: 2 title + 7 rows + #8 + #9), so a 3-line title costs one
#       content row on every page of that menu.
Check 'menu: no blank padding rows and the page counter rides the title line' `
    (($menuText -notmatch 'CS2U_PAD_LABEL') -and `
     ($menuText -notmatch 'shown < CS2U_MENU_ROWS') -and `
     ($menuText -match 'SetMenuTitle\(m, "%s  %d/%d"') -and `
     ($menuText -notmatch '\\n第 %d/%d 页')) `
    'a padded page or a third title line came back'

# 1.0.46 (docs\65 §7): the movement source is the ONE switch that decides which model
# runs (docs\56 section 3 fans it onto both package enables).  Two managed rows for that
# decision is what let the cs1.6 page hide its own switch: turning it off made the layer
# dead, and CS2U_KeyApplicable collapses cs16movement_* keys on a dead layer -- the row
# that had just been flipped disappeared with the rest of the section.
# Read the two files here rather than reusing $layoutText / $coreSrcText: both are
# assigned further down this script, and a null here silently turns a check into a
# tautology on the negative clauses.
$layoutRetiredText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')
$coreSetText       = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
Check 'movement: the source is the only writer of the enables and the default model' `
    (($paramsText -notmatch 'CS2U_ParamAdd\("cs2movement_enable"') -and `
     ($paramsText -notmatch 'CS2U_ParamAdd\("cs16movement_enable"') -and `
     ($paramsText -notmatch 'CS2U_ParamAdd\("cs16movement_default_model"') -and `
     ($layoutRetiredText -match 'StrEqual\(key, "cvar:cs2movement_enable", false\)') -and `
     ($layoutRetiredText -match 'StrEqual\(key, "cvar:cs16movement_enable", false\)') -and `
     ($layoutRetiredText -match 'StrEqual\(key, "cvar:cs16movement_default_model", false\)') -and `
     $coreSetText -match "owned by cs2u_movement_source") `
    'docs\65 section 7: the source must stay the only writer of the two enables'

Check 'menu: row-budget ruler exists with three shapes' `
    ($menuText -match 'void CS2U_MenuRuler\(int client, int shape\)') -and `
    ($menuText -match 'int rows = \(shape == 0\) \? 9 : 7;') -and `
    ($allText -match 'sm_cs2u_menuruler')
Check 'menu: advanced view on/off rows' ($menuText -match '"adv\.on"' -and $menuText -match '"adv\.off"')
Check 'menu: back/previous/next labels' ($menuText -match 'CS2U_PREV_LABEL' -and $menuText -match 'CS2U_NEXT_LABEL' -and $menuText -match 'CS2U_BACK_LABEL')
Check 'menu: 7 content rows + disabled group headers' ($menuText -match '#define CS2U_MENU_ROWS\s+7' -and $menuText -match 'CS2U_RowHeader' -and $menuText -match 'ITEMDRAW_DISABLED')
Check 'menu: a group header never ends a page' ($menuText -match 'g_bRowHeader\[end - 1\]')
Check 'menu: auth gate + 权限不足 denial' ($menuText -match 'CS2U_AuthCheck\(' -and $menuText -match '权限不足')
Check 'menu: ROOT rows only in the advanced view' ($menuText -match 'CS2U_Advanced\(' -and $menuText -match 'g_iParamAccess\[idx\] == PARAM_ACCESS_ROOT')
Check 'menu: MENU-SELECT telemetry' ($menuText -match 'MENU-SELECT')
Check 'menu: config reload reloads both layers' ($menuText -match 'CS2U_MenuCfgReload\(')
$layoutText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')
Check 'layout: built-in default layout' ($layoutText -match 'void CS2U_MenuCfgDefaults')
# Strengthened 2026-12-10: presence of the fallback is not enough. A menu.cfg that
# merely failed to parse (a UTF-8 BOM was sufficient) used to clear the strict auth
# table, so every ADMIN-flagged client silently fell back to the SourceMod flag path.
# The import must be BOM tolerant, the fallback must NOT clear auth, and a rejection
# that keeps a previously loaded table must say so.
Check 'layout: fail-closed fallback + log' `
    ($layoutText -match 'MENU-CONFIG-FALLBACK' -and $layoutText -match 'void CS2U_MenuCfgFallback' -and `
     $layoutText -match 'CS2U_KvImportInto' -and `
     $layoutText -match 'MENU-CONFIG-FALLBACK-KEEP-AUTH' -and `
     $layoutText -match 'MENU-CONFIG-BOM' -and `
     ($layoutText -notmatch '(?s)void CS2U_MenuCfgFallback\(const char\[\] reason\).{0,200}CS2U_AuthClear'))
Check 'layout: 20 configurable-key cap' ($layoutText -match 'CS2U_MENU_CFG_MAX_KEYS\s+20')
Check 'layout: hot reload entry' ($layoutText -match 'bool CS2U_MenuCfgReload')
Check 'layout: menu.cfg shipped' (Test-Path (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg'))
$authText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_auth.sp')
Check 'auth: SteamID wins over group + conflict log' ($authText -match 'AUTH-CONFLICT' -and $authText -match 'chosen=steamid')
Check 'auth: OK/DENIED logs' ($authText -match 'AUTH-OK' -and $authText -match 'AUTH-DENIED')
Check 'auth: flag fallback when lists are empty' ($authText -match 'source, maxlen, "flag"')
Check 'auth: group membership via SourceMod groups' ($authText -match 'GetAdminGroupCount' -and $authText -match 'FindAdmGroup')
# ---- 9c. the menu was the last user of the preset container ---------------
# docs\65 section 3.1: the vanilla page was DELETED with its subject -- its three
# rows were the movement source (row 1 of every view), a second writer for the same
# managed cvar, and a paragraph of prose.  What replaced it in slot 1 is the
# local-assists page.  Pinned: the old page, its handler and its confirm row are
# gone; slot 1 renders the new page; no row renderer for a preset came back.
Check 'menu: the vanilla page is gone and its slot renders local assists' `
    (($menuText -notmatch 'void CS2U_MenuPresets\(') -and `
     ($menuText -notmatch 'void CS2U_MenuVanilla\(') -and `
     ($menuText -notmatch 'public int MenuHandler_Vanilla\(') -and `
     ($menuText -notmatch 'CS2U_ActionUseVanilla\(') -and `
     ($menuText -match 'void CS2U_MenuLocal\(int client, int page\)') -and `
     ($menuText -match 'public int MenuHandler_Local\(') -and `
     ($codeMenu -notmatch 'MenuHandler_Presets') -and `
     ($menuText -notmatch '%s（%s）%s')) `
    'the vanilla page (or a preset row renderer) came back'

# docs\65 section 3.3 put a HARD BOUNDARY on this page ("the server cannot press a key
# for a player"), and docs\66 §5.1 measured the half of it that IS open: an IN_JUMP the
# server ORs into the command is honoured by the engine, so an assist is possible while a
# pure lift is not.  docs\71 built the assists on that measurement.  What this gate still
# pins is the part that did NOT change: the two client rows are text panels (the bind
# string is in the file, the server does not run it), the page says UNVERIFIED where the
# physics is unmeasured, and the four assist switches are managed parameters -- not bare
# sm_cvar instructions that would vanish on restart.
Check 'menu: the local page keeps its text panels and marks what is unverified' `
    (($menuText -match 'void CS2U_ActionBhopBind\(int client\)') -and `
     ($menuText -match 'void CS2U_ActionCjAuto\(int client\)') -and `
     ($menuText -match 'bind \\"MWHEELUP\\" \\"\+jump\\"') -and `
     ($menuText -match 'local_unverified') -and `
     ($menuText -match 'UNVERIFIED') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_bhop_hold"[^\n]*PARAM_GROUP_LOCAL') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_duck_pop_auto"[^\n]*PARAM_GROUP_LOCAL')) `
    'docs\65 §3.3 / docs\71: a text row must not pretend to be an actuator, and an assist must be managed'

# ---- docs\71: four ASSIST switches, two scopes ------------------------------
# Owner's instruction: "需要的可能只有按住跳跃键自动连跳、按住蹲键自动小跳，同时做成
# 两种开关，全服的和个人的".  Both features exist in both scopes, the personal pair is
# the (cvar, group) pair CS2U_KeyGroup files under 个人, the two groups are forced onto
# separate pages, and the three 1.0.47 KZ switches have moved back to the cs16 page --
# they are model knobs, and leaving them here pushed the 全服 block onto two pages.
Check 'menu: the local page groups the four assists 个人 / 全服' `
    (($menuText -match '个人 / Personal') -and `
     ($menuText -match '全服 / Server-wide') -and `
     ($menuText -match 'StrEqual\(key, "cvar:cs16movement_bhop_hold"\)') -and `
     ($menuText -match 'StrEqual\(key, "cvar:cs16movement_duck_pop_hold"\)') -and `
     ($menuText -match 'void CS2U_RowBreakAtGroup\(int group\)') -and `
     ($menuText -match 'CS2U_RowBreakAtGroup\(1\);') -and `
     ($menuText -match 'if \(end > start && g_bRowBreak\[end\]\)') -and `
     ($layoutText -match 'CS2U_PushAct\(CS2U_CTX_LOCAL, "bhop_bind"\)') -and `
     ($layoutText -notmatch 'act:duck_pop_hold')) `
    'docs\71: two scopes, one rule (whose key is the permission slip)'

Check 'menu: the four assists are plain managed switches, two scopes each' `
    (($paramsText -match 'CS2U_ParamAdd\("cs16movement_bhop_hold"[^\n]*PARAM_GROUP_LOCAL') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_duck_pop_hold"[^\n]*PARAM_GROUP_LOCAL') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_bhop_auto"[^\n]*PARAM_GROUP_LOCAL') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_duck_pop_auto"[^\n]*PARAM_GROUP_LOCAL') -and `
     ($paramsText -match '按住跳跃连跳（个人）') -and `
     ($paramsText -match '按住蹲键小跳（个人）') -and `
     ($paramsText -match '按住跳跃连跳（全服）') -and `
     ($paramsText -match '按住蹲键小跳（全服）') -and `
     ($menuText -match 'void CS2U_AssistHint\(int client, const char\[\] cvar, bool on\)') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_duck_slide"[^\n]*PARAM_GROUP_CS16')) `
    'docs\71: one switch per row; the KZ switches moved to the cs16 group'

# 1.0.47 (docs\65 section 3.3 class B): 53 + the three KZ switches the local-assists
# page owns (duck_slide / duck_air / air_duck).  They already existed as cs16 ConVars
# with default 0; registering them here is what makes them persist.
# 1.0.46 (docs\65 §7): 56 - 2 -- cs2movement_enable and cs16movement_enable left the
# table.  They are written by CS2U_ApplyMovementSource() from cs2u_movement_source, and
# a second managed row for them was a second writer for the same decision.
# 1.0.46 (docs\65 §9): 54 - 1 -- cs16movement_default_model is derived from the movement
# source now (0/1/2 map 1:1), so it is not a knob of its own.
# docs\71: 56 + 4 -- the four ASSIST switches the local page now carries, two scopes
# each: cs16movement_bhop_hold / _duck_pop_hold (个人, the player's own key is the
# permission slip) and cs16movement_bhop_auto / _duck_pop_auto (全服, no key needed).
# Registered personal-first: registration order is the shipped order.local order.
Check 'params: 59 managed parameters' (([regex]::Matches($paramsText, '\bp = CS2U_ParamAdd\(')).Count -eq 59)

# ---- 12d. movement source (1.0.45, docs\56) ----------------------------------
# The root page's first row is the ONE switch that decides which movement module
# runs. Two properties matter and neither is visible in a compile: the value has to
# be a MANAGED cvar (that is what makes "point at one and it stays" true -- it rides
# the persisted table, there is no separate save step), and the fan-out has to write
# the documented combination (docs\56 section 3):
#   cs2     -> cs2movement_enable 1 / cs16movement_enable 0
#   cs1.6   -> BOTH on, default model 2 (cs16 rebuilds its basis on the cs2 layer,
#              docs\51 section 5.7)
#   vanilla -> both off
$coreSrcText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
Check 'movement: the source cvar is created by the management layer' `
    ($coreSrcText -match 'CreateConVar\("cs2u_movement_source",\s*"1"' -and `
     $coreSrcText -match 'FCVAR_NOTIFY, true, 0\.0, true, 2\.0\)')
$applyBody = [regex]::Match($coreSrcText, '(?s)void CS2U_ApplyMovementSource\(int source\)\s*\{(.*?)\n\}').Groups[1].Value
Check 'movement: the source fans out onto the documented enable combination' `
    (($applyBody -match 'if \(source == 2\)') -and ($applyBody -match 'if \(source == 1\)') -and `
     ([regex]::Matches($applyBody, 'SetConVarInt\(mv, 1\)').Count -eq 2) -and `
     ($applyBody -match 'SetConVarInt\(cs16, 1\)') -and `
     ([regex]::Matches($applyBody, 'SetConVarInt\(cs16, 0\)').Count -eq 2) -and `
     ([regex]::Matches($applyBody, 'CS2U_SourceSetModel\([012]\)').Count -eq 3)) `
    'see docs\56 section 3 and docs\65 section 9 (the model is written by the source)'

# ---- 9c. water-depth slowdown (movement 0.5.3 / 1.0.10) --------------------
$waterPath = Join-Path $SrcDir 'movement\cs2movement_water.sp'
$waterText = if (Test-Path $waterPath) { Get-Content -Raw -Encoding UTF8 $waterPath } else { '' }
Check 'patch: movement_water new module is in src/movement' (Test-Path $waterPath)
# 1.0.45: three speed-target functions, not two.  The cs1.6 model derives its own
# target from the cs1.6 weapon table instead of calling CS2M_MoveEngineTarget(), so
# water (and injury) had to be applied there too or the "shared layer" claim in
# docs\56 section 5.1 was false for half the servers.  The count is pinned because
# this layer has to reach EVERY target function -- a new target that forgets it is
# the bug this gate exists for.
Check 'patch: water layer is called from every speed-target function (3)' `
    (([regex]::Matches($allText, 'speed = CS2M_WaterApply\(client, speed\);')).Count -eq 3)
Check 'patch: water runs after the injury cap' `
    ($allText -match 'speed = CS2M_InjuryApply\(client, speed\);\s*\r?\n\s*speed = CS2M_WaterApply\(client, speed\);')
Check 'movement: water gate is survivor-only and alive-only' `
    ($waterText -match 'if \(!CS2M_IsSurvivor\(client\) \|\| !IsPlayerAlive\(client\)\)')
Check 'movement: water factor is linear in depth and never raises speed' `
    ($waterText -match '1\.0 - slowdown \* \(float\(level\) / float\(CS2M_WATER_MAX_LEVEL\)\)' -and $waterText -match 'adjusted >= speed')
Check 'movement: water cvars are clamped by config validate' `
    ($allText -match 'CS2M_ConfigValidateFloat\("cs2movement_water_slowdown", 0\.0, 0\.8\)' -and `
     $allText -match 'CS2M_ConfigValidateInt\("cs2movement_water_enable", 0, 1\)')
Check 'movement: water factor is latched through the air phase (1.0.19)' `
    ($waterText -match 'g_iWaterAirLatch\[client\] > 0' -and `
     $waterText -match 'FL_ONGROUND' -and `
     $waterText -match 'CreateConVar\("cs2movement_water_air_lock", "1"' -and `
     $allText -match 'CS2M_ConfigValidateInt\("cs2movement_water_air_lock", 0, 1\)')
Check 'params: water pair is managed' `
    (($managed -contains 'cs2movement_water_enable') -and ($managed -contains 'cs2movement_water_slowdown'))
# docs\38 §6.1/§6.3: the licence is ONE concept on ONE field.  Both numbers are stated
# on mv+0x3C in the CheckParameters PRE callback, so the engine's MIN and its three
# multipliers (surface / constraint / velocity modifier) apply to our ceiling instead of
# being erased by a post-0x38 write.  Read inline: $moveText is loaded further down.
$licenceMove = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement_move.sp')

# 1.0.40 (docs\53 7.10): the movement/cs16 status sentences moved to their owner.
# The gates below look THERE and also require the management layer to call the
# printer -- checking only the text would pass even if nobody printed it.
$statusText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2movement_status.sp')
$coreTextEarly = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
$licenceCvar = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement.sp')
Check 'movement: the licence is stated on mv+0x3C in the PRE hook, standing and ducked' `
    ($licenceMove -match 'stock bool CS2M_MoveLicencePreEnabled\(\)' -and `
     $licenceMove -match 'ceiling = ducking \? g_flDuckLicence\[client\] : g_flSpeedLicence\[client\]' -and `
     $licenceMove -match 'CS2M_MoveStoreFloat\(view_as<Address>\(mv\) \+ view_as<Address>\(0x3c\), ceiling\)' -and `
     $licenceCvar -match 'CreateConVar\("cs2movement_licence_pre", "0"')
Check 'movement: the licence PRE path stands down for IN_SPEED and retires the post write' `
    ($licenceMove -match '0x00020000' -and `
     $licenceMove -match 'g_iLicencePreWalkSkips\+\+' -and `
     $licenceMove -match 'if \(!CS2M_MoveLicencePreEnabled\(\) && CS2M_MoveLicenceEnabled\(\)')
# P1-2 made the per-player cap resolve ONE client per SetupMove call.  A regression
# there does not look like a crash: it looks like a cap that quietly stops landing.
# The three path counters have to be readable from sm_cs2u_status, not only from a
# one-shot LogMessage at the first hit.
Check 'core: status prints the engine-cap fast-path counters (P1-2)' `
    (($statusText -match 'engine cap: hits=%d arg=%d self=%d scan=%d skipped_non_survivor=%d') -and `
     $coreTextEarly -match 'CS2UE_PrintStatus\(client\)' -and `
     $licenceMove -match 'g_iEngineSpeedArgHits\+\+' -and `
     $licenceMove -match 'g_iEngineSpeedScanHits\+\+')
# docs\44 §4: the walk-key stand-down is only provable if the branch that took it is
# countable.  Same reasoning as the engine-cap line above, one layer down.
Check 'core: status prints the licence PRE path counters (walk-key stand-down)' `
    (($statusText -match 'licence: pre=%d writes=%d walk_skips=%d') -and `
     $coreTextEarly -match 'CS2UE_PrintStatus\(client\)' -and `
     $licenceMove -match 'g_iLicencePreWalkSkips\+\+')
Check 'layout: water group is pushed into the move order' `
    ($layoutText -match 'PARAM_GROUP_WATER' -and $layoutText -match 'CS2U_PushCvar\(CS2U_CTX_MOVE, g_sParamCvar\[i\]\)')
Check 'layout: an older menu.cfg cannot hide a new parameter' `
    ($layoutText -match 'void CS2U_OrderAppendMissing' -and $layoutText -match 'CS2U_OrderAppendMissing\(c\)')
Check 'menu: water rows get their own group header' `
    ($menuText -match '水面减速' -and $menuText -match 'cs2movement_water_')
# docs\56 phase 2b-2: EnsureWater existed to inject the water pair into PRESETS
# that predated it.  With one table left, the equivalent promise is about that
# table: a settings block written before the water pair existed must LOAD (the
# keys it does not carry simply keep their shipped defaults) rather than be
# rejected for missing keys.  CS2U_ValidateSettings iterates the managed table and
# skips an absent key -- this pins that it still does.
$cfgTextEarly = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_config.sp')
Check 'config: a settings block missing newer keys is legal, not rejected' `
    ($cfgTextEarly -match '(?s)bool CS2U_ValidateSettings.{0,900}CS2U_ABSENT') `
    'ValidateSettings must treat an absent key as "no value", not as a bad one'
Check 'core: status prints the water layer' `
    ($statusText -match '"water: enable=%d slowdown=%\.3f' -and `
     $coreTextEarly -match 'CS2UE_PrintStatus\(client\)')

# This block used to count the entries of the built-in cs2_full preset (39 --
# "every managed value, explicitly").  The claim that survives without presets is
# the one underneath it: a SAVE writes every managed parameter, so what comes back
# after a restart is the whole table and not a patch of it.  Count the writes
# inside CS2U_ConfigWriteInternal and require one per managed parameter.
$writeFn = ''
$wi0 = $cfgTextEarly.IndexOf('bool CS2U_ConfigWriteInternal(')
if ($wi0 -ge 0) {
    $we0 = $cfgTextEarly.IndexOf("`n}", $wi0)
    if ($we0 -gt $wi0) { $writeFn = $cfgTextEarly.Substring($wi0, $we0 - $wi0) }
}
Check 'config: a save writes every managed setting' `
    (($writeFn -match 'for \(int i = 0; i < g_iParamCount; i\+\+\)') -and `
     ($writeFn -match 'CS2U_ParamRaw\(i, raw') -and `
     ($writeFn -match 'kv\.SetString\(g_sParamCvar\[i\], raw\)'))

# ---- 9d. per-weapon speed table (1.0.11) ----------------------------------
$wpnText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_weapon.sp')
# Count the class names inside the ordered array only: the header comment also
# quotes "weapon_rifle" in its file-format example.
$wpnBlock = ''
$wi = $wpnText.IndexOf('g_sWpnClass[CS2U_WEAPON_COUNT]')
$we = $wpnText.IndexOf('};', $wi)
if ($wi -ge 0 -and $we -gt $wi) { $wpnBlock = $wpnText.Substring($wi, $we - $wi) }
$wpnClasses = [regex]::Matches($wpnBlock, '"weapon_[a-z0-9_]+"')
Check 'weapons: 18 weapon classes in the ordered table' `
    ($wpnText -match '#define CS2U_WEAPON_COUNT\s+18' -and $wpnClasses.Count -eq 18) `
    ("classes={0}" -f $wpnClasses.Count)
Check 'weapons: default and current arrays exist' `
    ($wpnText -match 'g_fWpnDefault\[CS2U_WEAPON_COUNT\]' -and $wpnText -match 'g_fWpnCurrent\[CS2U_WEAPON_COUNT\]')
Check 'weapons: edit writes the movement cfg back immediately' `
    ($wpnText -match 'bool CS2U_WeaponWriteFile' -and `
     $wpnText -match 'configs/cs2movement_weapons\.cfg' -and `
     $wpnText -match 'RenameFile\(bak, path\)' -and $wpnText -match 'RenameFile\(path, tmp\)')
Check 'weapons: reset restores the shipped defaults' `
    ($wpnText -match 'bool CS2U_WeaponResetAll' -and $wpnText -match 'g_fWpnDefault\[i\]')
Check 'weapons: chat input has a timeout, a cancel word and a range guard' `
    ($wpnText -match '#define CS2U_WEAPON_INPUT_TIMEOUT' -and `
     $wpnText -match '取消' -and `
     $wpnText -match 'CS2U_WEAPON_MIN_SPEED' -and `
     $wpnText -match 'GetGameTime\(\) - g_fWpnInputAt\[client\]')
Check 'weapons: console surface registered' `
    ($wpnText -match 'RegAdminCmd\("sm_cs2u_weapons"' -and $wpnText -match 'ADMFLAG_ROOT')

# docs\56 phase 3b-2b: the cs1.6 table has to be edited IN PLACE. That file carries
# two keys the menu does not manage (weapon_autoshotgun, weapon_grenade_launcher) and
# a header explaining which numbers are [table] vs [choice]; a rewrite-from-table --
# which is exactly what the cs2 path legitimately does -- would drop them and silently
# send those two guns back to the engine cap. The gate reads the writer and pins the
# three properties that make that impossible: per-line copy, no table-driven
# regeneration, and a refuse-to-write guard when no managed key was recognised.
$cs16Writer = [regex]::Match($wpnText,
    '(?s)bool CS2U_WeaponWriteCs16File\(char\[\] err, int errLen\)\s*\{(.*?)\n\}').Groups[1].Value
Check 'weapons: the cs1.6 write edits in place and cannot drop unmanaged keys' `
    (($cs16Writer -match 'ReadLine\(') -and `
     ($cs16Writer -match 'WriteLine\("%s", line\)') -and `
     ($cs16Writer -notmatch 'g_sWpnClass\[i\]') -and `
     ($cs16Writer -match 'replaced == 0')) `
    'in-place copy + refuse-empty are both required; a regenerated table loses two keys'
Check 'menu: weapon page + handler + row ids' `
    ($menuText -match 'void CS2U_MenuWeapon\(' -and `
     $menuText -match 'public int MenuHandler_Weapon\(' -and `
     $menuText -match '"wpn:%d"' -and $menuText -match '"wpn:reset"')
Check 'menu: weapon page is ROOT-only' `
    ($menuText -match '(?s)void CS2U_MenuWeapon\(int client, int page\).*?CS2U_TIER_ROOT')
Check 'menu: weapon entry row is in the move order and the shipped menu.cfg' `
    ($layoutText -match 'CS2U_PushAct\(CS2U_CTX_MOVE, "weapon_speeds"\)' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg')) -match 'act:weapon_speeds')
# 1.0.50 (docs\65 §十): the cs1.6 table got its own page and its own file, and the two
# edits are INDEPENDENT -- the owner's worry was "does changing a cs2 number move a
# cs1.6 number?", so the gate pins the separation rather than trusting the wording:
#   * the page/handler/ids exist and are bound to the cs1.6 marker (cw:);
#   * the setter picks the file from the CALLER's table argument, never from
#     cs2u_movement_source (that is what used to make one page follow the source);
#   * the pending chat input remembers which table it was opened for.
$menuCfgCs16W = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg')
Check 'menu: the cs1.6 weapon table has its own page and its own file' `
    (($menuText -match 'void CS2U_MenuCs16Weapon\(int client, int page\)') -and `
     ($menuText -match 'public int MenuHandler_Cs16Weapon\(') -and `
     ($menuText -match '"cw:%d"') -and `
     ($menuText -match '"cw:reset"') -and `
     ($menuText -match 'CS2U_WeaponRefresh\(CS2U_WPN_TBL_CS16\)') -and `
     ($layoutText -match 'StrEqual\(id, "cs16_weapons"\)') -and `
     ($layoutText -match 'CS2U_PushAct\(CS2U_CTX_CS16, "cs16_weapons"\)') -and `
     ($menuCfgCs16W -match 'act:cs16_weapons')) `
    'the cs1.6 page, its entry row, or the upgrade fallback went missing'

Check 'weapons: the two tables are edited independently of the movement source' `
    (($wpnText -match '#define CS2U_WPN_TBL_CS16') -and `
     ($wpnText -match '(?s)bool CS2U_WeaponSet\(int idx, float speed, char\[\] msg, int msgLen, int table') -and `
     ($wpnText -match '(?s)if \(table == CS2U_WPN_TBL_CS16\)\s*\{\s*g_fCs16WpnCurrent\[idx\] = speed') -and `
     ($wpnText -match 'g_iWpnInputTable\[client\]') -and `
     ($wpnText -notmatch 'GetConVarInt\(g_cvUMovementSource\) == 2')) `
    'a write path went back to following the movement source -- that is how an edit lands in the wrong file'

# An operator-edited table must survive a deploy.  Both were copied unconditionally
# until 1.0.50, so every deploy silently restored the shipped numbers (measured on the
# bed: M16 300 -> 215 after one deploy).
$depText = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'deploy.ps1')
# 1.0.50a (docs\65 §十.3): the owner asked for the table's entry to sit directly under
# the switch that enables the table ("put it below 'is the speed table on'").  Both the
# built-in layout and the upgrade path have to agree, or a fresh install and an
# upgraded server show two different page orders.
$defsStart = $layoutText.IndexOf('void CS2U_MenuCfgDefaults()')
$defsForWpnOrder = ''
if ($defsStart -ge 0) {
    $defsStop = $layoutText.IndexOf("`n}", $defsStart)
    if ($defsStop -gt $defsStart) { $defsForWpnOrder = $layoutText.Substring($defsStart, $defsStop - $defsStart) }
}
Check 'layout: the weapon-table entry follows its enable switch' `
    (($defsForWpnOrder -match '(?s)"cs2movement_weapon_speed_mode".{0,200}CS2U_PushAct\(CS2U_CTX_MOVE, "weapon_speeds"\)') -and `
     ($defsForWpnOrder -match '(?s)"cs16movement_weapons_enable".{0,200}CS2U_PushAct\(CS2U_CTX_CS16, "cs16_weapons"\)') -and `
     ($layoutText -match 'CS2U_OrderEnsureAfter\(ctx, "cvar:cs2movement_weapon_speed_mode", "act:weapon_speeds"\)') -and `
     ($layoutText -match 'CS2U_OrderEnsureAfter\(ctx, "cvar:cs16movement_weapons_enable", "act:cs16_weapons"\)')) `
    'the entry row drifted away from its switch, or the upgrade path still appends it'

# A number above the ceiling is not a live speed.  Both pages must print which value
# binds and mark the rows that exceed it -- measured confusion: 250 -> 1000 changed
# nothing because cs2movement_maxspeed was 320.
Check 'menu: both weapon pages state the binding ceiling and mark over-cap rows' `
    (($menuText -match 'cs2movement_maxspeed"\)') -and `
     ($menuText -match '"sv_maxspeed"\)') -and `
     ($menuText -match '上限 %\.0f') -and `
     ($menuText -match '超上限') -and `
     ([regex]::Matches($menuText, 'capCs2 > 1\.0 && speed > capCs2').Count -ge 1) -and `
     ([regex]::Matches($menuText, 'capCs16 > 1\.0 && speed > capCs16').Count -ge 1)) `
    'without the ceiling on screen, an over-cap value reads as "my edit did nothing"'

Check 'deploy: the editable weapon tables are not overwritten' `
    (($depText -match 'configs\\cs2movement_weapons\.cfg''\) ''addons\\sourcemod\\configs\\cs2movement_weapons\.cfg'' \$true') -and `
     ($depText -match 'configs\\cs16movement_weapons\.cfg''\) ''addons\\sourcemod\\configs\\cs16movement_weapons\.cfg'' \$true')) `
    'both weapon tables must be installed only when missing'

# 1.0.50a: an upgraded menu.cfg already carries the entry (1.0.11 appended it at the
# bottom), so "add it when missing" never fired -- the placement check is now about the
# RELOCATION path.
Check 'layout: an older menu.cfg still gets the weapon entry, under its switch' `
    ($layoutText -match 'CS2U_OrderEnsureAfter\(ctx, "cvar:cs2movement_weapon_speed_mode", "act:weapon_speeds"\)')

# docs\56 phase 3 added 15 SHARED keys to the cs1.6 page (water 2 / injury 7 /
# engine_speed, duck_speed, lowspeed_sustain, maxspeed, base_speed, apply_global).
# They are PARAM_GROUP_MOVE/_INJURY/_WATER, so CS2U_OrderAppendMissing's group
# filter never reaches them for the cs16 context -- an upgraded server (deploy keeps
# its old menu.cfg) therefore opened that page WITHOUT them.  The fix appends them
# by name; this gate pins the list two ways: it must equal what the shipped
# menu.cfg's order.cs16 carries (so the two cannot drift apart), and it must NOT
# contain a crouch-slide key (that state machine does not run under cs16 -- a row
# there would be a knob that does nothing).
$layoutCfg = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg')
$cs16OrderRaw = [regex]::Match($layoutCfg, '"order\.cs16"\s*"([^"]*)"').Groups[1].Value
$shippedShared = @($cs16OrderRaw -split ',' |
    ForEach-Object { $_.Trim() } |
    Where-Object { $_ -like 'cvar:cs2movement_*' } |
    ForEach-Object { $_.Substring(5) } |
    Sort-Object)
$sharedBlock = ''
$sb = $layoutText.IndexOf('char cs16Shared[')
if ($sb -ge 0) {
    $sbe = $layoutText.IndexOf('};', $sb)
    if ($sbe -gt $sb) { $sharedBlock = $layoutText.Substring($sb, $sbe - $sb) }
}
$codeShared = @([regex]::Matches($sharedBlock, '"(cs2movement_[a-z_]+)"') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object)
$sharedDiff = Compare-Object $shippedShared $codeShared
# Body of CS2U_OrderAppendMissing, used below: a character WINDOW into the whole file
# broke as soon as the function grew (1.0.50 appended act:cs16_weapons), and a window
# is the wrong tool for "inside this function" anyway.
$appendBody = [regex]::Match($layoutText,
    '(?s)void CS2U_OrderAppendMissing\(int ctx\)\s*\{(.*?)\n\}').Groups[1].Value
$defaultsBlock = ''
$db = $layoutText.IndexOf('void CS2U_MenuCfgDefaults()')
if ($db -ge 0) {
    $dbe = $layoutText.IndexOf("`n}", $db)
    if ($dbe -gt $db) { $defaultsBlock = $layoutText.Substring($db, $dbe - $db) }
}
Check 'layout: an older menu.cfg still reaches the 15 shared keys on the cs1.6 page' `
    (($shippedShared.Count -eq 15) -and ($sharedBlock -ne '') -and (@($sharedDiff).Count -eq 0) -and `
     ($sharedBlock -notmatch 'crouch_slide') -and `
     ($appendBody -match 'CS2U_PushCs16Shared\(ctx\)') -and `
     ($defaultsBlock -match 'CS2U_PushCs16Shared\(CS2U_CTX_CS16\)')) `
    ("shipped={0} code={1} diff={2}" -f $shippedShared.Count, $codeShared.Count, (($sharedDiff | ForEach-Object { $_.SideIndicator + $_.InputObject }) -join ' '))
$coreTextForWpn = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
Check 'weapons: say handler consumes the line before the chat aliases' `
    ($coreTextForWpn -match 'if \(CS2U_WeaponHandleInput\(client, sArgs\)\)')

# ---- 9e. every non-ASCII PowerShell script carries a UTF-8 BOM -------------
# PowerShell 5.1 reads a .ps1 without a BOM as ANSI: a Chinese string then turns
# into mojibake and can even break the parser (a stray byte eats a quote).  This
# is how the runtime suites failed once, so it is a contract now.
$badScripts = @()
foreach ($ps1 in @(Get-ChildItem (Join-Path $ProjectRoot 'tools') -Filter *.ps1) +
                  @(Get-ChildItem (Join-Path $ProjectRoot 'tests') -Filter *.ps1) +
                  @(Get-ChildItem (Join-Path $ProjectRoot 'tests\lib') -Filter *.ps1 -ErrorAction SilentlyContinue)) {
    $bytes = [System.IO.File]::ReadAllBytes($ps1.FullName)
    $hasNonAscii = $false
    foreach ($b in $bytes) { if ($b -gt 127) { $hasNonAscii = $true; break } }
    if (-not $hasNonAscii) { continue }
    if (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)) {
        $badScripts += $ps1.Name
    }
}
Check 'tooling: non-ASCII .ps1 files have a UTF-8 BOM' ($badScripts.Count -eq 0) ($badScripts -join ', ')

# ---- P2: the mechanical members of the dead-code family --------------------
# docs/41 section 5 row 8 pointed at a "delivery report section 2" that was never
# committed, so nobody could close that row by reading it. tools\deadcode.ps1 makes
# the question answerable instead: dead ConVar handles, functions never referenced
# (plugin callbacks excluded -- SourceMod looks those up by name), config keys no code
# string names, and comments pointing at a docs\NN that is gone. The human half of P2
# -- does a description read true -- is out of scope and says so in its header.
& (Join-Path $PSScriptRoot 'deadcode.ps1') -Quiet
Check 'tooling: no dead cvars, functions or config keys in handwritten code' ($LASTEXITCODE -eq 0)

# ---- 9f. environment adaptation (1.0.12) ----------------------------------
$envPath = Join-Path $SrcDir 'cs2u_env.sp'
Check 'env: module present' (Test-Path $envPath)
$envText = if (Test-Path $envPath) { Get-Content -Raw -Encoding UTF8 $envPath } else { '' }
$cfgTextEnv  = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_config.sp')
$coreTextEnv = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
$entryTextEnv = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')
$sharedText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_shared.sp')

Check 'env: probe reads the only trusted tick source' `
    ($envText -match 'GetTickInterval\(\)' -and $envText -match 'IsDedicatedServer\(\)' -and $envText -match 'MaxClients')
# docs\54 D9: the env page no longer copies the thresholds -- it asks the feel
# package.  So the pin is now two-sided: the delegate exists in the management
# layer, AND the bands still exist in the module that owns them.  (The old
# version asserted the literals in cs2u_env.sp, which is exactly the duplication
# D9 removed; keeping it would have forced the copy back.)
Check 'env: tick bands are asked of the feel module, not copied (D9)' `
    ($envText -match 'CS2FE_ResolvedProfile') -and `
    ((@('28.5','31.5','57.0','63.5','65.5') | Where-Object { $allText -notmatch [regex]::Escape($_) }).Count -eq 0)
Check 'env: tickrate plugins are reported as inference, never as a detection' `
    ($envText -match '推断 L4DToolZ' -and $envText -notmatch '已检测到 tickrate_enabler')
Check 'env: profile is NOT a managed parameter (capacity untouched)' `
    ($managed -notcontains 'cs2feel_spread_tick_profile') -and `
    ($sharedText -match 'CS2U_MAX_PARAMS\s+64' -and $sharedText -match 'CS2U_MAX_ENTRIES\s+64')
Check 'env: profile travels on its own channel' `
    ($envText -match '#define CS2U_ENV_CVAR_PROFILE\s+"cs2feel_spread_tick_profile"' -and `
     $envText -match 'FindConVar\(CS2U_ENV_CVAR_PROFILE\)')
Check 'env: apply is refused without a fresh preview' `
    ($envText -match 'g_bEnvPreviewOk\[client\]' -and $envText -match 'CS2U_ENV_PREVIEW_TTL')
Check 'env: apply is all-or-nothing (snapshot + restore on failure)' `
    ($envText -match 'void CS2U_EnvRestoreUndo' -and `
     $envText -match 'CS2U_EnvRestoreUndo\(\);' -and `
     $envText -match 'g_bEnvUndoProfile')
Check 'env: undo restores memory and the env section' `
    ($envText -match 'bool CS2U_EnvUndo' -and $envText -match 'env-undo' -and `
     $envText -match 'g_bEnvPersist = g_bEnvUndoPersist')
Check 'env: undo message counts the profile channel too' `
    ($envText -match 'int items = g_iEnvUndoItems \+ \(g_bEnvUndoProfile \? 1 : 0\);')
Check 'env: never writes an sv_* value' `
    ((($envText | Select-String -Pattern 'SetConVar[A-Za-z]*\([^)]*"sv_' -AllMatches).Matches.Count -eq 0) -and `
     (($envText | Select-String -Pattern 'ServerCommand\([^)]*sv_' -AllMatches).Matches.Count -eq 0) -and `
     ($envText -match 'sv_maxupdaterate') )
Check 'env: managed items go through the validated path' `
    ($envText -match 'CS2U_ParamSet\(idx, g_sEnvPlanValue' )
Check 'env: command is ROOT-only' `
    ($envText -match 'RegAdminCmd\("sm_cs2u_env"' -and $envText -match 'ADMFLAG_ROOT')
Check 'env: env section is written and read back' `
    ($cfgTextEnv -match 'JumpToKey\("env", true\)' -and $cfgTextEnv -match 'CS2U_EnvLoadFromConfig')
Check 'env: stored adaptation is re-asserted after a map change' `
    ($allText -match 'void CS2U_EnvApplyStored' -and $envText -match 'ENV-PROFILE-RECLAIM' -and `
     $entryTextEnv -match 'CS2U_EnvOnMapStart\(\)')
Check 'env: a tick change is reported, not silently patched' `
    ($envText -match 'ENV-CHANGED' -and $envText -match 'void CS2U_EnvCheckDrift')
Check 'env: menu page + handler + entry row' `
    ($menuText -match 'void CS2U_MenuEnv\(' -and `
     $menuText -match 'public int MenuHandler_Env\(' -and `
     $menuText -match '"env\.preview"' -and $menuText -match '"env\.apply"' -and `
     $menuText -match '"env\.undo"' -and $menuText -match '"env\.detail"')
Check 'env: entry row is ROOT-only for a GENERIC admin (E-8)' `
    ($menuText -match '(?s)if \(StrEqual\(id, "env_adapt"\)\)\s*\r?\n\s*return g_iClientTier\[client\] >= CS2U_TIER_ROOT;')
Check 'env: layout pushes the row and the old-config fallback covers it' `
    ($layoutText -match 'CS2U_PushAct\(CS2U_CTX_MOVE, "env_adapt"\)' -and `
     $layoutText -match 'CS2U_OrderHas\(ctx, "act:env_adapt"\)' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg')) -match 'act:env_adapt')
Check 'env: menudump covers the page' ($menuText -match 'CS2U_MenuEnv\(0, 0\);')

# ---- 9h. menu row ids are data, not guesses (1.0.14) ----------------------
# 1.0.13's env page split "env.preview:0" by ':' and read parts[1] -> "0", so
# every action row silently did nothing. The row id uses a DOT; MenuEmit appends
# ":<page>". These three checks pin the parse AND keep a client-free replay path.
Check 'menu: env row ids are parsed by the dot, not the colon' `
    ($menuText -match 'StrEqual\(key, "env\.preview"\)' -and `
     $menuText -match 'StrContains\(key, ":"\)' -and `
     $menuText -notmatch 'StrEqual\(parts\[1\], "(detail|preview|apply|undo)"\)')
Check 'menu: a row id can be replayed without a client (regression surface)' `
    ($envText -match 'RegAdminCmd\("sm_cs2u_menusel"' -and `
     $envText -match 'CS2U_EnvAction\(client, info, false\)' -and `
     $menuText -match 'bool CS2U_EnvAction\(int client, const char\[\] info, bool reRender\)')
# 1.0.46 (docs\65 §8): "does EVERY row do something?" was unanswerable, because the
# caller decided "handled" from the info PREFIX -- `routed = starts with act:` -- so an
# act: row whose id had no branch produced neither an action nor a log line.  Pinned in
# both directions: the chain returns a tri-state, a NONE is LOGGED, and the RCON probe
# drives the same function (a probe with its own copy of the switch would prove nothing).
Check 'menu: an act row with no branch is logged, and RCON drives the same dispatcher' `
    (($menuText -match 'int CS2U_DispatchAct\(int client, const char\[\] id\)') -and `
     ($menuText -match 'CS2U_ACT_NONE') -and `
     ($menuText -match '(?s)acted == CS2U_ACT_NONE\).{0,120}CS2U_NoteUnhandled') -and `
     ($sharedText -match '#define CS2U_ACT_SWITCHED') -and `
     ($envText -match 'CS2U_DispatchAct\(client, id\)') -and `
     ($menuText -notmatch 'bool routed =')) `
    'a prefix-only "routed" test came back, or the probe stopped using the real chain'

# 1.0.46 (docs\65 §8), found by driving EVERY row through sm_cs2u_menusel on the bed:
# six action rows called QueryClientConVar / ClientCommand with client == 0 and threw
# "Client index 0 is invalid", which cut their own function short -- the row looked
# half-executed and SourceMod printed a stack trace instead of an answer.  A menu click
# always carries a client; the console path must not throw.
Check 'menu: client-only calls are guarded, and the probe can drive act rows' `
    (($menuText -match 'bool CS2U_ClientLive\(int client\)') -and `
     ([regex]::Matches($menuText, 'CS2U_ClientLive\(client\)').Count -ge 6) -and `
     ($menuText -match '(?s)CS2U_ClientLive\(client\).{0,180}QueryClientConVar\(client') -and `
     ($envText -match 'StrEqual\(kind, "act", false\)') -and `
     ($envText -match 'StrEqual\(kind, "cyc", false\)')) `
    'an unguarded QueryClientConVar came back, or the probe lost its act/cyc spelling'

Check 'menu: the env page echoes the last action in its title' `
    ($menuText -match '上次：' -and $sharedText -match 'g_sEnvLastMsg')
Check 'env: status page prints the measured environment' `
    ($coreTextEnv -match '"env: hz=%\.2f dedicated=%d')

# ---- 9g. per-team scope (1.0.13) ------------------------------------------
# The movement layers have been survivor-gated since 0.4.7; the feel layers were
# the last per-player path open to every team.  These checks keep that closed and
# keep the one genuinely un-gateable channel (engine physics) honest.
$entryTextTeam = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')
$moveText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement_move.sp')
$moveCfgText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement_config.sp')
Check 'team: feel layers are skipped for the infected team' `
    ($coreTextEnv -match 'bool CS2U_ShouldRunFeel' -and `
     $coreTextEnv -match 'GetClientTeam\(client\) != CS2U_TEAM_INFECTED' -and `
     $entryTextTeam -match 'if \(CS2U_ShouldRunFeel\(client\)\)')
Check 'team: the gate skips ONLY the infected (survivors/spectators unchanged)' `
    ($sharedText -match '#define CS2U_TEAM_INFECTED\s+3' -and `
     $moveCfgText -match '#define CS2M_TEAM_SURVIVOR\s+2' -and `
     $coreTextEnv -notmatch 'GetClientTeam\(client\) != 2\b')
Check 'team: the gate is switchable and defaults on' `
    ($coreTextEnv -match 'CreateConVar\("cs2u_feel_survivor_only", "1"' -and `
     $coreTextEnv -match 'cs2u_feel_survivor_only')
$gateCount = ([regex]::Matches($allText, 'CS2M_IsSurvivor\(')).Count
$skipCount = ([regex]::Matches($allText, 'g_iSkipNotSurvivor\+\+')).Count
Check 'team: movement keeps a survivor gate on every per-player write path' `
    (($gateCount -ge 12) -and ($skipCount -ge 5)) `
    ("gates={0} counters={1}" -f $gateCount, $skipCount)
Check 'team: engine physics never writes sv_maxspeed (it capped the Charger)' `
    (($moveText -notmatch 'SetConVar\w*\(\s*g_cvSVMaxspeed') -and `
     ($moveText -notmatch 'SetConVar\w*\(\s*FindConVar\("sv_maxspeed"\)'))
Check 'team: status reports the gate counters and the shared-physics boundary' `
    ($coreTextEnv -match 'team gate: feel_survivor_only=' -and `
     $statusText -match 'global physics: apply_global=' -and `
     $statusText -match 'sv_maxspeed is never written')

$visualText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_visual.sp')
Check 'visual: bullet_impact hooked' ($visualText -match 'HookEvent\("bullet_impact"')
Check 'visual: server-side beam drawn' ($visualText -match 'TE_SetupBeamPoints' -and $visualText -match 'TE_SendToAll')

# ---- 9b. dispatch and symbol integrity ------------------------------------
$entryText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')
$configText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_config.sp')
Check 'entry: feel OnPlayerRunCmd dispatched' ($entryText -match 'CS2FE_OnPlayerRunCmd\(')
Check 'entry: movement OnPlayerRunCmd dispatched' ($entryText -match 'CS2UE_OnPlayerRunCmd\(')
Check 'entry: no dead OnPostThink forward' ($entryText -notmatch 'public\s+void\s+OnPostThink')
# 1.0.39: order inside the callback, not merely "both are called".  cs16 derives its
# movement basis from angles[1] and feel writes that angle, so a swap would silently
# put a cs1.6 client's walk direction on its own recoil (docs/51 5.7 measured it).
# Pinning by index is the only form that fails when the two blocks move.
$runCmdAt = $entryText.IndexOf('public Action OnPlayerRunCmd')
$runCmdBody = if ($runCmdAt -ge 0) { $entryText.Substring($runCmdAt) } else { '' }
$iMove = $runCmdBody.IndexOf('CS2UE_OnRunCmd(client')
$iFeel = $runCmdBody.IndexOf('CS2FE_OnPlayerRunCmd(client')
Check 'entry: movement runs BEFORE feel inside OnPlayerRunCmd (1.0.39)' `
    ($iMove -ge 0 -and $iFeel -ge 0 -and $iMove -lt $iFeel) `
    "cs16 reads angles[1]; feel writes it -- feel must not run first any more"

# ---- 9c. the second package (docs/53) -------------------------------------
# The movement engine package must be buildable on its own, which is only true
# if it never touches the management layer.  Its single historical management
# reference was CS2U_PREFIX, and that is a #define, not a symbol -- so the
# contract is "no CS2U_* except the log prefix".  This is the fact that makes
# the split possible; a grep is enough to keep it true.
$pkgFiles = New-Object System.Collections.ArrayList
[void]$pkgFiles.Add($pkgEntry)
[void]$pkgFiles.Add((Join-Path $SrcDir 'cs2movement_status.sp'))
Get-ChildItem (Join-Path $SrcDir 'movement') -Filter *.sp | ForEach-Object { [void]$pkgFiles.Add($_.FullName) }
Get-ChildItem $SrcDir -Filter 'cs16movement*.sp' | ForEach-Object { [void]$pkgFiles.Add($_.FullName) }
# docs\54 stage 3: the contract registrations are a rendered fragment now, and the
# gates below read CreateNative lines -- so the fragment has to be part of $pkgText
# or "the package publishes a non-empty surface" would judge half the surface.
[void]$pkgFiles.Add((Join-Path $SrcDir 'cs2movement_link_register.inc'))
$pkgRaw  = ($pkgFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_ }) -join "`n"
# Match code, not prose: several comments narrate how the old single package used
# to call CS2U_ScheduleStartupPersist, and a doc comment must not make the gate red.
$pkgText = "$pkgRaw" -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
$pkgEntryText = Get-Content -Raw -Encoding UTF8 $pkgEntry
Check 'split: the movement package entry exists with its own identity' `
    ((Test-Path $pkgEntry) -and `
     ([regex]::Matches($pkgEntryText, 'public\s+Plugin\s+myinfo')).Count -eq 1 -and `
     # The version must be the movement module's macro, never a literal: the
     # unified entry's own header records the time a hand-typed upstream version
     # went stale.  One owner, or the two drift.
     $pkgEntryText -match 'version\s*=\s*CS2M_VERSION')

# Callback surface, pinned in BOTH directions.  A missing callback means the
# package is incomplete; an EXTRA one is worse -- an earlier draft answered
# OnPlayerRunCmd here only to silence an unused-symbol warning, which would have
# run the movement model twice per tick on any server that deployed both files.
# That is what this check exists to prevent, and it is why it compares sets
# instead of checking for presence.
$pkgCallbacks = [regex]::Matches($pkgEntryText, '(?m)^public\s+(?:void|Action)\s+(On[A-Za-z0-9_]+)\s*\(') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$pkgRequired = @('OnClientDisconnect','OnClientPutInServer','OnConfigsExecuted',
                 'OnGameFrame','OnMapStart','OnPluginEnd','OnPluginStart') | Sort-Object
$pkgExtra   = @($pkgCallbacks | Where-Object { $pkgRequired -notcontains $_ })
$pkgMissing = @($pkgRequired | Where-Object { $pkgCallbacks -notcontains $_ })
Check 'split: the package answers exactly the lifecycle set it owns' `
    ($pkgExtra.Count -eq 0 -and $pkgMissing.Count -eq 0) `
    ("extra=" + ($pkgExtra -join ',') + " missing=" + ($pkgMissing -join ','))

# Registration and implementation must pair up, in both directions: a CreateNative
# whose callback does not exist fails at load time; a Native_* wrapper nobody
# registers is dead code that reads like a working export. Neither is visible in
# a compile, and both are exactly the kind of half-finished edit this split will
# produce 30 more of.
$regNames = @([regex]::Matches($pkgText, 'CreateNative\("([A-Za-z0-9_]+)",\s*([A-Za-z0-9_]+)\)'))
$impls    = @([regex]::Matches($pkgText, '(?m)^public\s+int\s+(Native_[A-Za-z0-9_]+)\s*\(') |
                  ForEach-Object { $_.Groups[1].Value })
$implSet  = @{}
foreach ($i in $impls) { $implSet[$i] = $true }
$regImpls = @($regNames | ForEach-Object { $_.Groups[2].Value })
$pubNames = @($regNames | ForEach-Object { $_.Groups[1].Value })
$badPair  = @($regImpls | Where-Object { -not $implSet.ContainsKey($_) })
$orphan   = @($impls    | Where-Object { $regImpls -notcontains $_ })
$dupPub   = @($pubNames | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name })
Check 'split: every CreateNative names an existing Native_ wrapper' ($badPair.Count -eq 0) `
    ("missing impl: " + ($badPair -join ','))
Check 'split: every Native_ wrapper is registered exactly once' ($orphan.Count -eq 0 -and $dupPub.Count -eq 0) `
    ("orphan=" + ($orphan -join ',') + " duplicate=" + ($dupPub -join ','))
Check 'split: the package publishes a non-empty native surface' ($pubNames.Count -ge 3) `
    ("published=" + $pubNames.Count)

# ---- stage D step 3: the feel entry (docs\54 §4) ----------------------------
# It compiles today and does NOT ship yet (package.ps1 still lists one binary),
# so these two gates pin the shape that every later step must preserve.  The
# second one is the invariant that must survive all of them: ONLY cs2unified
# answers OnPlayerRunCmd -- a second answerer runs the feel layers twice per
# tick, which is the failure the movement package's own header warns about.
$feelEntryText = Get-Content -Raw -Encoding UTF8 $feelEntry
$feelEntryCode = $feelEntryText -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
Check 'split: the feel package entry exists with its own identity' `
    ((Test-Path $feelEntry) -and `
     ([regex]::Matches($feelEntryText, 'public\s+Plugin\s+myinfo')).Count -eq 1 -and `
     $feelEntryText -match 'version\s*=\s*CS2F_VERSION' -and `
     $feelEntryCode -match 'RegPluginLibrary\("cs2feel"\)' -and `
     $feelEntryCode -match 'RegPluginLibrary\(CS2_CONTRACT_FEEL\)')
Check 'split: the feel package entry answers no OnPlayerRunCmd' `
    (-not ($feelEntryCode -match 'public\s+(?:void|Action)\s+OnPlayerRunCmd\s*\(') -and `
     ($feelEntryCode -match 'void\s+OnPluginStart') -and `
     ($feelEntryCode -match 'void\s+OnPluginEnd'))

# The whole point of stage B: the management layer must not touch an engine
# global, because after the split those globals live in another plugin. Comments
# are stripped first -- several of them narrate the old coupling on purpose.
$mgmtFiles = @(Get-ChildItem $SrcDir -Filter 'cs2u_*.sp' | ForEach-Object { $_.FullName }) +
             @((Join-Path $SrcDir 'cs2unified.sp'))
$mgmtCode  = (($mgmtFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_ }) -join "`n") `
             -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
$engText   = ((Get-ChildItem (Join-Path $SrcDir 'movement') -Filter *.sp) |
                  ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }) +
             ((Get-ChildItem $SrcDir -Filter 'cs16movement*.sp') |
                  ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }) +
             ((Get-ChildItem (Join-Path $SrcDir 'feel') -Filter *.sp) |
                  ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName })
$engGlobals = [regex]::Matches(($engText -join "`n"),
    '(?m)^\s*(?:static\s+)?(?:int|float|bool|char|Handle|ConVar|ArrayList|StringMap)\s+(g_[A-Za-z0-9_]+)') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$leaked = @($engGlobals | Where-Object { [regex]::IsMatch($mgmtCode, ('\b' + $_ + '\b')) })
Check 'split: the management layer reads no engine global (stage C entry ticket)' `
    ($leaked.Count -eq 0) `
    ("still reads: " + ($leaked -join ', '))

# ---- stage C: the engine link (1.0.42, docs/53) ------------------------------
# The management layer reaches the engine ONLY through a cs2u_*_link.sp file: the
# wrapper owns the "is the package loaded" guard and the fallback answer. A call
# added directly to a cs2u_* file would compile and pass every review, then raise
# a native error every call on a server where the package refused to load.
# 2026-12-11 (docs\54 D17): one loop, one rule, N packages.  Stage C wrote these
# gates against a single file name; the feel package (stage D) gets the same
# contract, and a second hand-written copy of the three checks would drift on the
# first edit.  Everything below consumes $linkCode / $declaredEng, so the rest of
# the block is unchanged.
$linkFiles = @(Get-ChildItem $SrcDir -Filter 'cs2u_*_link.sp' -File | ForEach-Object { $_.FullName })
Check 'split: at least one engine link exists' ($linkFiles.Count -ge 1) ("found=" + $linkFiles.Count)

# docs\54 stage 3 (the deferred contract generator): the 32 names of the package
# boundary live in ONE table (tools\link_contract.json) and are rendered into five
# fragments.  A hand edit to a fragment, or a table edit nobody rerendered, IS the
# drift this gate exists to catch -- it is the same failure D1 was, one edit later.
# -Check renders in memory, compares with src\, and exits non-zero on a difference.
$genScript = Join-Path $PSScriptRoot 'gen_engine_link.ps1'
$genTable  = Join-Path $PSScriptRoot 'link_contract.json'
$genOut    = @()
$genOk     = $false
try {
    $genOut = @(& $genScript -Check 2>&1)
    $genOk  = ($LASTEXITCODE -eq 0)
} catch {
    $genOut = @($_.Exception.Message)
}
Check 'split: the generated link contract matches tools\link_contract.json' `
    ($genOk -and (Test-Path $genScript) -and (Test-Path $genTable)) `
    (($genOut | Where-Object { $_ -match 'DRIFT|differs|missing' }) -join '; ')

# The declarations moved out of the link files into rendered fragments, so every
# set below has to read the fragments too -- otherwise "the link declares nothing"
# would satisfy the bijection gates vacuously.
$linkDeclFiles = @(Get-ChildItem $SrcDir -Filter 'cs2u_*_link_natives.inc' -File | ForEach-Object { $_.FullName })
$linkCode = ((($linkFiles + $linkDeclFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_ }) -join "`n") -replace '(?s)/\*.*?\*/', '') -replace '(?m)//.*$', ''
# The declared surface, needed by FOUR gates below (optional marks, the
# wrapper<->native bijection, link->package registration, and any future
# contract table).
$declaredEng = [regex]::Matches($linkCode, '(?m)^native\s+\w+\s+([A-Za-z0-9_]+)\s*\(') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$mgmtNoLinkFiles = @((Get-ChildItem $SrcDir -Filter 'cs2u_*.sp' |
        Where-Object { $_.Name -notmatch '_link\.sp$' } | ForEach-Object { $_.FullName }) +
    @((Join-Path $SrcDir 'cs2unified.sp')))
$mgmtNoLinkCode = (($mgmtNoLinkFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_ }) -join "`n") `
    -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
# Call-shaped references only: the MarkNativeAsOptional list quotes names inside
# strings, and the shared constants (CS16_MODEL_* etc.) are bare words.  CS2F_ is
# in the list since stage D: the feel package is an engine too now.
$directEng = [regex]::Matches($mgmtNoLinkCode, '(?<![A-Za-z0-9_])(CS2M_[A-Za-z0-9_]+|CS16_[A-Za-z0-9_]+|CS2F_[A-Za-z0-9_]+)\s*\(') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
Check 'split: management calls the engine only through the link' `
    ($directEng.Count -eq 0) `
    ("direct calls: " + ($directEng -join ', '))

# Every wrapper must carry the guard, chunk-wise: splitting at wrapper
# definitions, a chunk without the guard means that wrapper would run
# engine-shaped logic (or an unbound native) on a server without the package.
# The `native` declarations are dropped first: they read like calls to the
# bijection regex below (`native bool CS2F_IsActive();` matches `CS2F_IsActive(`),
# and with two link files concatenated they landed inside the previous wrapper's
# chunk -- reported as "CS2UE_StateOf calls two natives".
$linkCode = ($linkCode -split "`n" | Where-Object { $_ -notmatch '^\s*native\s' }) -join "`n"
$wrapperChunks = @(([regex]::Split($linkCode, '(?m)(?=^(?:bool|int|void|Action)\s+CS2(?:UE|FE)_[A-Za-z0-9_]+\()')) |
    Where-Object { $_ -match '^(bool|int|void|Action)\s+CS2(?:UE|FE)_' })
# The flag name differs per link (g_bEngineLink / g_bFeelLink); the RULE does not.
$unguarded = @($wrapperChunks | Where-Object { $_ -notmatch 'if \(!g_b(?:Engine|Feel)Link\)' })
Check 'split: every engine-link wrapper guards on the link flag' `
    ($unguarded.Count -eq 0 -and $wrapperChunks.Count -ge 20) `
    ("unguarded: " + (($unguarded | ForEach-Object { ($_ -split '\(')[0].Trim() }) -join ', '))
# docs\54 stage D: with more than one link file, a total count can be satisfied by
# one file while another has no wrapper at all (a renamed or emptied file would
# pass every other gate vacuously).  Each link must carry at least one.
$emptyLinks = @($linkFiles | Where-Object {
    $c = ((Get-Content -Raw -Encoding UTF8 $_) -replace '(?s)/\*.*?\*/', '') -replace '(?m)//.*$', ''
    -not ($c -match '(?m)^(?:bool|int|void|Action)\s+CS2(?:UE|FE)_')
})
Check 'split: every engine link file carries at least one wrapper' `
    ($emptyLinks.Count -eq 0) `
    ("no wrapper in: " + (($emptyLinks | ForEach-Object { Split-Path -Leaf $_ }) -join ', '))

# Bijective pairing, chunk-wise: every declared native is called by EXACTLY ONE
# wrapper, and every wrapper calls exactly one. This is the gate that catches a
# name collision like two printers sharing one wrapper: the compile passes, the
# call-shaped gate passes, and the cs1.6 status line silently prints movement
# text -- unless the structure itself is checked.
$wrapperNative = @{}
foreach ($chunk in $wrapperChunks) {
    $wname = ([regex]::Match($chunk, '(?m)^(?:bool|int|void|Action)\s+(CS2(?:UE|FE)_[A-Za-z0-9_]+)\(')).Groups[1].Value
    $calls = [regex]::Matches($chunk, '(?<![A-Za-z0-9_])(CS2M_[A-Za-z0-9_]+|CS16_[A-Za-z0-9_]+|CS2F_[A-Za-z0-9_]+)\s*\(') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    if ($wname) { $wrapperNative[$wname] = @($calls) }
}
$dupCalls   = @($wrapperNative.Keys | Where-Object { $wrapperNative[$_] -is [array] -and $wrapperNative[$_].Count -gt 1 })
$calledNatives = @($wrapperNative.Values | ForEach-Object { $_ } | Sort-Object -Unique)
$uncalled   = @($declaredEng | Where-Object { $calledNatives -notcontains $_ })
$unknown    = @($calledNatives | Where-Object { $declaredEng -notcontains $_ })
Check 'split: wrappers and declared natives pair one-to-one' `
    ($dupCalls.Count -eq 0 -and $uncalled.Count -eq 0 -and $unknown.Count -eq 0 -and $wrapperNative.Count -ge 20) `
    ("multi: " + (($dupCalls | ForEach-Object { "$_=$($wrapperNative[$_][0])" }) -join ', ') +
     " uncalled: " + ($uncalled -join ', ') + " unknown: " + ($unknown -join ', '))

# 2026-12-11 (docs\54 D1, the root cause of the phantom native): the link
# DECLARES a surface and the package REGISTERS one.  The gates above compare
# link<->wrapper and link<->marks, so a name declared and marked but never
# registered passed all of them -- CS2M_Cmd_SelfTest did, and the only symptom
# was "Native is not bound" on a shipped menu row.  This is the missing edge,
# written in the same direction as its neighbours: link -> package.
# docs\54 stage D: TWO packages publish natives now, so "registered" is the
# union of both packages' CreateNative lists.  The feel side has to include the
# generated module, not just the entry: four of its natives are created by
# CS2F_AskPluginLoad2 inside cs2feel_core.sp.
$feelPubFiles = @($feelEntry) + @(Get-ChildItem (Join-Path $SrcDir 'feel') -Filter *.sp | ForEach-Object { $_.FullName }) + `
                @((Join-Path $SrcDir 'cs2feel_link_register.inc'))
$feelPubCode  = ((($feelPubFiles | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_ }) -join "`n") -replace '(?s)/\*.*?\*/', '') -replace '(?m)//.*$', ''
$feelRegNames = [regex]::Matches($feelPubCode, 'CreateNative\("([A-Za-z0-9_]+)"') |
    ForEach-Object { $_.Groups[1].Value }
$allPubNames  = @(@($pubNames) + @($feelRegNames) | Sort-Object -Unique)
$notRegistered = @($declaredEng | Where-Object { $allPubNames -notcontains $_ })
Check 'split: every declared engine native is registered by the package' `
    ($notRegistered.Count -eq 0) `
    ("declared but never CreateNative'd: " + ($notRegistered -join ', '))

# The optional marks in AskPluginLoad2 must cover exactly the declared native
# surface: a declaration without a mark fails the load when the package is
# absent (the crash this split exists to remove); a mark without a declaration
# is a name that drifted from the link file.
# docs\54 stage 3: the marks are a rendered fragment included inside AskPluginLoad2,
# so the name set is the entry PLUS that fragment.  Reading only the entry would
# report all 32 names as unmarked.
$unifiedText0 = ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')) + "`n" +
                 (Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_link_marks.inc')))
# Judge the include STRUCTURE on comment-stripped code: the entry's own header
# explains the absence of <dhooks> in prose, and a prose match is how the first
# version of this gate went red on its own explanation (docs/50 section 5).
$unifiedCode0 = $unifiedText0 -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
$markedOpt = [regex]::Matches($unifiedText0, 'MarkNativeAsOptional\("([A-Za-z0-9_]+)"\)') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$unmarked = @($declaredEng | Where-Object { $markedOpt -notcontains $_ })
$stray = @($markedOpt | Where-Object { $declaredEng -notcontains $_ })
Check 'split: every declared engine native is marked optional, and vice versa' `
    ($unmarked.Count -eq 0 -and $stray.Count -eq 0) `
    ("unmarked: " + ($unmarked -join ', ') + " stray: " + ($stray -join ', '))

# The package publishes the library name the link asks for, and the DHooks gate
# lives HERE -- a gate left behind in the unified entry would keep the whole
# blast radius the split exists to remove.
$pkgEntryCode0 = $pkgEntryText -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
Check 'split: the package registers the library the link asks for' `
    ($pkgEntryCode0 -match 'RegPluginLibrary\("cs2movement"\)')
Check 'split: the DHooks gate lives in the package, not the unified entry' `
    (($pkgEntryCode0 -match 'DHOOKS-GATE') -and `
     ($pkgEntryCode0 -match 'APLRes_Failure') -and `
     (-not ($unifiedCode0 -match 'DHOOKS-GATE')) -and `
     (-not ($unifiedCode0 -match 'SetFailState')))
Check 'split: the unified entry compiles no engine source and no dhooks include' `
    ((-not ($unifiedCode0 -match '#include\s+"movement/')) -and `
     (-not ($unifiedCode0 -match '#include\s+"cs16movement')) -and `
     (-not ($unifiedCode0 -match '#include\s+"cs2movement_status\.sp"')) -and `
     (-not ($unifiedCode0 -match '#include\s+"cs2movement_api\.sp"')) -and `
     (-not ($unifiedCode0 -match '#include\s+"feel/')) -and `
     (-not ($unifiedCode0 -match '#include\s+<dhooks>')) -and `
     ($unifiedCode0 -match '#include\s+"cs2u_engine_link\.sp"') -and `
     ($unifiedCode0 -match '#include\s+"cs2u_feel_link\.sp"') -and `
     ($unifiedCode0 -match '#include\s+"cs2movement_constants\.inc"'))

# Token match, not substring: the console commands are named sm_cs2u_*, which is a
# different thing from a management SYMBOL and must not trip this. The lookbehind
# requires a non-identifier character before CS2U_.
$mgmtSym = '(?<![A-Za-z0-9_])CS2U_(?!PREFIX)[A-Za-z]'
Check 'split: the movement package names no management symbol except CS2U_PREFIX' `
    (-not [regex]::IsMatch($pkgText, $mgmtSym)) `
    ("would be unbuildable on its own; hit: " + (([regex]::Matches($pkgText, $mgmtSym) | ForEach-Object { $_.Value }) -join ','))

# The same rule for the feel package (docs\54 stage D): it must be buildable on
# its own, so the only CS2U_ it may name is the log prefix.  Reuses the code
# blob that the registration gate above already built.
Check 'split: the feel package names no management symbol except CS2U_PREFIX' `
    (-not [regex]::IsMatch($feelPubCode, $mgmtSym)) `
    ("would be unbuildable on its own; hit: " + (([regex]::Matches($feelPubCode, $mgmtSym) | ForEach-Object { $_.Value }) -join ','))

# 1.0.42 stage C prerequisite: compile-time constants the management layer speaks
# (model enum, switch state machine, physics-ready, movement version) live in ONE
# include both entries reach, so they cannot drift between the two smx.
$constInc = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2movement_constants.inc')
$movHead  = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement.sp')
$cs16Head = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_shared.sp')
# docs\54 stage D step 1: the feel tree joins the same contract, through its own
# patch pass (patches\feel_constants), so the version the LOAD line prints has
# one definition even after feel stops being compiled into this plugin.
$feelCore = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'feel\cs2feel_core.sp')

# 2026-12-11 (docs\54 D5): "the package is loaded" and "the package publishes the
# surface this file declares" are two different questions, and only the first one
# is answerable by the library name alone.  The tag is the second one; both sides
# must name the MACRO rather than a literal, because a literal on either side is
# exactly how the two drift apart without anything failing to compile.
Check 'split: the package publishes the contract tag the link requires' `
    ($constInc -match '#define CS2_CONTRACT_MOVEMENT\s+"cs2movement\.api\d+"' -and `
     $pkgText  -match 'RegPluginLibrary\(CS2_CONTRACT_MOVEMENT\)' -and `
     $linkCode -match 'LibraryExists\(CS2_CONTRACT_MOVEMENT\)' -and `
     $linkCode -match 'ENGINE-LINK-PARTIAL')

# 2026-12-11 (docs\54 D11): SourcePawn cannot forward a variadic `any ...` to
# another variadic function, so the reply helper cannot be delegated -- the three
# copies are a language constraint, not laziness.  What CAN be checked is that
# they are the same four lines: a body that drifts prints one path's status with
# a different prefix, and the only symptom is a log line that no longer greps.
$replyFiles = [ordered]@{
    'CS2U_Reply'          = (Join-Path $SrcDir 'cs2u_core.sp')
    'CS2M_StatusReply'    = (Join-Path $SrcDir 'cs2movement_status.sp')
    'CS2UEngineLinkReply' = (Join-Path $SrcDir 'cs2u_engine_link.sp')
}
$replyBodies = @()
foreach ($fn in $replyFiles.Keys) {
    $code = (Get-Content -Raw -Encoding UTF8 $replyFiles[$fn]) -replace '(?s)/\*.*?\*/', '' -replace '(?m)//.*$', ''
    $m = [regex]::Match($code, ('(?s)void\s+' + $fn + '\s*\([^)]*any\s+\.\.\.\)\s*\{(.*?)\n\}'))
    if ($m.Success) { $replyBodies += (($m.Groups[1].Value -replace '\s+', ' ').Trim()) }
}
$distinctBodies = @($replyBodies | Sort-Object -Unique)
Check 'split: the three reply helpers are one body' `
    ($replyBodies.Count -eq 3 -and $distinctBodies.Count -eq 1 -and $distinctBodies[0].Length -gt 40) `
    ("found={0} distinct={1}" -f $replyBodies.Count, $distinctBodies.Count)
Check 'split: the shared constants include exists and carries the cross-package vocabulary' `
    (($constInc -match '#define CS2M_VERSION') -and `
     ($constInc -match '#define CS2F_VERSION') -and `
     ($constInc -match '#define CS2_CONTRACT_FEEL') -and `
     ($constInc -match 'CS16_MODEL_BASELINE') -and ($constInc -match 'CS16_STATE_FAILSAFE') -and `
     ($constInc -match '#define CS16_PHYSICS_READY') -and `
     ($constInc -match '_cs2movement_constants_included'))
Check 'split: the engine files no longer define the shared constants locally' `
    (-not ($movHead -match '#define CS2M_VERSION') -and `
     -not ($movHead -match '#define CS16_PHYSICS_READY') -and `
     -not ($cs16Head -match 'CS16_MODEL_BASELINE\s*=\s*0') -and `
     -not ($cs16Head -match '#define CS16_PHYSICS_READY') -and `
     -not ($feelCore -match '#define CS2F_VERSION')) `
    "a second definition would compile in one build and drift in the other"
Check 'split: every engine head includes the constants (every entry reaches them)' `
    (($movHead -match '#include "cs2movement_constants\.inc"') -and `
     ($cs16Head -match '#include "cs2movement_constants\.inc"') -and `
     ($feelCore -match '#include "cs2movement_constants\.inc"'))

# 1.0.42: `native` declarations are excluded on purpose. The link file DECLARES
# the engine's published surface, and the engine DEFINES it -- same name, two
# compilation units, which is the split contract rather than a duplicate. Two
# DEFINITIONS of one name are still the failure this check exists for.
$defs = [regex]::Matches($allText,
    '(?m)^\s*(?:public|stock|static|forward)?\s*(?:void|int|float|bool|char|Action|APLRes|MRESReturn|Handle|any)\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(') |
    ForEach-Object { $_.Groups[1].Value }
$dupeFuncs = $defs | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }
Check 'merge: no duplicate function definitions' ($dupeFuncs.Count -eq 0) ($dupeFuncs -join ', ')

$coreText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
Check 'core: master switch gates write commands' (([regex]::Matches($coreText, 'Management layer is disabled')).Count -ge 4)
# A hot reload returns the previous instance's cvar handle and CreateConVar leaves
# the old value in place (measured 2026-12-10: sentinel 9.9.9 survived a reload of a
# 1.0.30 build). sm_cs2u_status prints this string and the P3 client driver refuses
# to measure on a mismatch, so the symptom was "the bed cannot be tested", not "the
# number looks odd". The fix re-asserts the compiled constant after creation; this
# check pins both halves plus the log word, because a silent repair would hide the
# next occurrence.
Check 'core: the version cvar cannot disagree with the loaded smx' `
    ($coreText -match 'CreateConVar\("cs2u_version", CS2U_VERSION' -and `
     $coreText -match 'GetConVarString\(g_cvUVersion, cvVersion' -and `
     $coreText -match 'SetConVarString\(g_cvUVersion, CS2U_VERSION\)' -and `
     $coreText -match 'VERSION-CONVAR-SYNC')

Check 'config: single edits persist then capture' ($configText -match 'bool ok = CS2U_ConfigWriteInternal' -and $configText -match 'CS2U_PersistLive')
Check 'config: startup .bak recovery' ($configText -match 'CONFIG-RESTORED-FROM-BAK' -and $configText -match 'CONFIG-RECOVERED-FROM-BAK')
Check 'config: simple_mode persisted' ($configText -match '"simple_mode"' -and $configText -match 'g_cvUSimpleMode')
Check 'params: validates ConVar registration' ($paramsText -match 'is not registered')

# ---- 10. config contract ---------------------------------------------------
$configText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_config.sp')
Check 'config: path is configs/cs2unified' ($configText -match 'configs/cs2unified/cs2unified\.cfg')
Check 'config: backup before export' ($configText -match 'RenameFile\(bak, path\)')
Check 'config: restore on export failure' ($configText -match 'RenameFile\(path, bak\)')
Check 'config: snapshot/rollback implemented' ($configText -match 'CS2U_Snapshot' -and $configText -match 'CS2U_Rollback')
Check 'config: traversal rewinds to root' ($configText -match 'kv\.Rewind\(\)')
# Extended 2026-12-10: "no sections at all" was not the only silent path. A file
# larger than g_sConfigText used to be imported as a TRUNCATED one; when the cut fell
# after "presets" the missing "settings" section was legal, so validation passed and
# CommitSettings cleared the persisted table. The reader now refuses oversize files by
# size, and a parsed file without a settings section keeps the table instead of
# wiping it.
Check 'config: rejects missing sections' `
    ($configText -match 'no settings/env sections' -and `
     $configText -match 'CONFIG-TOO-LARGE' -and `
     $configText -match 'CONFIG-WARN-NO-SETTINGS' -and `
     ([regex]::Matches($configText, 'CS2U_CommitSettings\(kv, settingsOk\)').Count -eq 1) -and `
     ($configText -match '(?s)if \(hasSettings\).{0,80}CS2U_CommitSettings'))
Check 'config: rollback is persisted' ($configText -match 'ROLLBACK-PERSIST-FAILED')
Check 'config: BOM-tolerant import' ($configText -match 'ImportFromString')

# ---- 11. required deploy assets -------------------------------------------
foreach ($rel in @(
    'gamedata\l4d2_cs2feel.txt',
    'gamedata\cs2movement.txt',
    'configs\cs2feel\weapons.cfg',
    'configs\cs2feel\native_baseline.cfg',
    'configs\cs2movement_weapons.cfg',
    'addon\cs2feel_r2_plugin.vpk'
)) {
    Check ("asset: {0}" -f $rel) (Test-Path (Join-Path $ProjectRoot $rel))
}

# Camera / recoil / trajectory decisions are rows inside the feel/visual pages.
# 1.0.51 (docs\69): the client half is stock-only.  The visual page no longer
# guides a Left4Neko cvar; it guides the engine's own decal pool, and the probe
# is that same cvar (r_decals: flags 0, engine.dll +0x33CEB0).
Check 'menu: client detect queries the stock decal cvar' `
    ($menuText -match 'void CS2U_ActionClient\(' -and `
     $menuText -match 'QueryClientConVar\(client, CS2U_CLIENT_DECAL_CVAR' -and `
     $menuText -match '#define CS2U_CLIENT_DECAL_CVAR\s+"r_decals"')
$recoilFn = ''
$ri = $menuText.IndexOf('bool CS2U_ApplyRecoil')
if ($ri -ge 0) {
    $end = $menuText.IndexOf("`n}", $ri)
    if ($end -gt $ri) { $recoilFn = $menuText.Substring($ri, $end - $ri) }
}
Check 'menu: recoil switch = 7 managed writes + 1 persist' `
    ((([regex]::Matches($recoilFn, 'CS2U_ParamSetValue\("cs2feel_(enable|recoil_mode|recoil_view_scale|recoil_scale|ballistics_mode|ballistics_scale|ballistics_yaw)"')).Count -eq 7) -and ($recoilFn -match 'CS2U_PersistLive\(persistMsg'))
Check 'menu: client ratio derived from live cvars' `
    ($menuText -match 'void CS2U_RecoilRatio\(' -and $menuText -match 'off / cam')
Check 'menu: trajectory mode is a managed + created cvar' `
    ($managed -contains 'cs2u_bmode' -and $allText -match 'CreateConVar\("cs2u_bmode"')
Check 'menu: trajectory mode row cycles three modes (TR-40 replaces the split)' `
    ($menuText -match 'CS2U_ActionBmode' -and $menuText -match 'CS2U_BMODE_TR40' -and $menuText -match '\(base \+ 1\) % 3')
Check 'menu: trajectory mode policy uses the stock decal probe' `
    ($menuText -match 'QueryClientConVar\(i, CS2U_CLIENT_DECAL_CVAR' -and `
     $menuText -match 'CS2U_BmodeDecalsOn' -and `
     (-not ($menuText -match 'QueryClientConVar\([^,]+,\s*"cs2feel_aimsync"')))
# 1.0.52 (docs\69 3.5 + docs\70): the separation is a SERVER knob with exactly
# TWO positions (vanilla / CS2), and the client module's one input is published
# through a REPLICATED cvar.  camera = recoil_scale*view_scale, bullet = camera +
# ballistics_scale, so the knob writes k onto view_scale and (m-k) onto
# ballistics_scale; ratio = (m-k)/k is what the getter patch multiplies by.
Check 'menu: three-profile camera/bullet knob publishes a replicated ratio' `
    ($menuText -match '#define CS2U_RATIO_COUNT\s+3' -and `
     $menuText -match '#define CS2U_CS2_CAM\s+[0-9.]+' -and `
     $menuText -match '#define CS2U_CS2_BULLET\s+[0-9.]+' -and `
     $menuText -match 'bool CS2U_RatioApply\(float camK, float bulletM' -and `
     $menuText -match 'bulletM / camK - 1\.0' -and `
     $menuText -match 'void CS2U_PublishAimRatio\(' -and `
     $menuText -match 'CS2U_ParamSetValue\("cs2feel_recoil_view_scale", viewS' -and `
     $menuText -match 'CS2U_ParamSetValue\("cs2feel_ballistics_scale", separated \? ballS' -and `
     ($allText -match 'CreateConVar\("cs2u_aim_ratio"[\s\S]{0,200}FCVAR_REPLICATED') -and `
     ($menuText -match 'QueryClientConVar\(client, "cs2u_client"'))
Check 'menu: auto policy has the three thresholds' `
    ($menuText -match 'u >= 0\.20 && u <= 0\.50' -and $menuText -match 'u > 0\.50')

# ---- 9b. client pack is zero-dependency (1.0.51, docs\69) -------------------
# The shipped client half used to be two files whose precondition was a client
# plugin loader.  These three checks pin the replacement: exactly one stock-only
# cfg, no Left4Neko string anywhere in what we ship as code/config, and the cfg
# must not set the cheat-flagged r_drawdecals (it can only read it).
$clientDir = Join-Path $ProjectRoot 'client'
$clientBin = Join-Path $clientDir 'bin'
$clientReadme = Join-Path $clientDir 'README.md'
# 1.0.59: the client half is a distributable folder (module + injector + two
# scripts + README).  The old single-cfg pack (1.0.51's r_decals trick) is gone,
# so the gates assert the shipped binaries and the retired file's absence.
Check 'client: distribution folder ships the module, the injector and the README' `
    ((Test-Path (Join-Path $clientBin 'cs2u_client.dll')) -and `
     (Test-Path (Join-Path $clientBin 'cs2u_launch.exe')) -and `
     (Test-Path $clientReadme) -and `
     (-not (Test-Path (Join-Path $clientDir 'cs2u_client.cfg'))) -and `
     (-not (Test-Path (Join-Path $clientDir 'cs2feel_aimsync.ini'))))
$clientReadmeText = if (Test-Path $clientReadme) { Get-Content -Raw -Encoding UTF8 $clientReadme } else { '' }
Check 'client: README documents both start modes, the log file and the no-write rule' `
    (($clientReadmeText -match '--watch') -and `
     ($clientReadmeText -match 'cs2u_launch\.exe') -and `
     ($clientReadmeText -match 'cs2u_client\.log') -and `
     ($clientReadmeText -match '不写游戏目录'))

# 1.0.51 retired the Left4Neko client half; 1.0.59 ships our own module instead.
# Comments and docs may name the retired component (history), but nothing that
# actually SHIPS may reference or resurrect it: no retired file, and no
# user-facing client text (README is markdown and explains the history).
$clientTexts = @()
foreach ($f in Get-ChildItem $clientDir -Recurse -File -Include *.cfg, *.cmd, *.ini) {
    $clientTexts += Get-Content -Raw -Encoding UTF8 $f.FullName
}
Check 'client: no retired Left4Neko component ships' `
    ((-not (Test-Path (Join-Path $clientDir 'cs2feel_aimsync.ini'))) -and `
     (-not (Test-Path (Join-Path $SrcDir 'cs2feel_aimsync.sp'))) -and `
     (-not (($clientTexts -join "`n") -match 'left4neko|aimsync')))

# ---- 10. cs1.6 movement scaffold# ---- 10. cs1.6 movement scaffold (step 4 / P0, no behaviour yet) -----------
$cs16Files = @('cs16movement.sp', 'cs16movement_shared.sp', 'cs16movement_model.sp', 'cs16movement_physics.sp')
$missingCs16 = @($cs16Files | Where-Object { -not (Test-Path (Join-Path $SrcDir $_)) })
Check 'cs16: module files present' ($missingCs16.Count -eq 0) ($missingCs16 -join ', ')

# 1.0.42 (stage C): the engine include chain moved to the PACKAGE entry; the
# unified entry has its own order (feel -> constants -> link -> management).
# Both orders are pinned: cs16movement_shared defines the surface the others
# use, and cs2u_engine_link must precede every cs2u_* file that calls it.
Check 'cs16: modules are included in dependency order (package entry)' `
    ($pkgEntryText -match 'movement/cs2movement\.sp[\s\S]*?cs16movement_shared\.sp[\s\S]*?cs16movement\.sp[\s\S]*?cs16movement_model\.sp[\s\S]*?cs16movement_physics\.sp')
Check 'cs16: entry point dispatches to the module (package owns lifecycle)' `
    ($pkgEntryText -match 'CS2M_OnPluginStart\(\)' -and `
     $pkgEntryText -match 'CS2M_OnConfigsExecuted\(\)' -and `
     $pkgEntryText -match 'CS16_OnMapStart\(\)' -and `
     $pkgEntryText -match 'CS16_OnClientPutInServer\(' -and `
     $pkgEntryText -match 'CS16_OnClientDisconnect\(' -and `
     $pkgEntryText -match 'CS16_ShutdownHooks\(\)')
Check 'split: the unified entry never calls engine lifecycle' `
    ((-not ($entryText -match 'CS2M_OnPluginStart\(\)')) -and `
     (-not ($entryText -match 'CS16_OnPluginStart\(\)')) -and `
     (-not ($entryText -match 'CS2M_OnConfigsExecuted\(\)')) -and `
     (-not ($entryText -match 'CS16_OnMapStart\(\)')) -and `
     (-not ($entryText -match 'CS16_OnGameFrame\(\)')) -and `
     (-not ($entryText -match 'CS2M_OnPluginEnd\(\)')) -and `
     (-not ($entryText -match 'CS16_ShutdownHooks\(\)'))) `
    "two drivers would register commands and install detours twice"
# 1.0.46: the preset capacities (16 / 64 entries) went out with the container --
# there is no second table to size.  What must stay sized is the table that is
# left plus the order lists that address it.
Check 'cs16: capacity covers the managed table and the order lists (64 / 64 / 48)' `
    ($sharedText -match 'CS2U_MAX_PARAMS\s+64' -and `
     $sharedText -match 'CS2U_MAX_ORDER\s+64' -and `
     $sharedText -match 'CS2U_ITEM_KEY_LEN\s+48')
$cs16Text = ''
foreach ($f in $cs16Files) {
    $p = Join-Path $SrcDir $f
    if (Test-Path $p) { $cs16Text += (Get-Content -Raw -Encoding UTF8 $p) }
}
Check 'cs16: module never writes a global sv_* value' `
    ((([regex]::Matches($cs16Text, 'SetConVar[A-Za-z]*\([^)]*"sv_')).Count -eq 0) -and `
     (([regex]::Matches($cs16Text, 'ServerCommand\([^)]*sv_')).Count -eq 0))

# ---- 11. cs1.6 model selection (step 4 / P1) -------------------------------
$cs16ModelText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_model.sp')
# Strengthened 2026-12-10: the write used to copy the live file line by line through
# a 512-byte buffer (truncating long lines, and leaving a half-written models.cfg with
# no usable backup when the export died). It must now use the rename-based sequence
# that cs2u_config.sp already proves, and the loader must cover the crash window that
# sequence opens (main file moved to .bak, process dies before the export).
# 1.0.46 (docs\65 §9): the model is GLOBAL.  This check used to require the
# per-SteamID writer (rename-based backup, rollback on a failed export).  The table is
# now a read-only legacy artifact: the loader still parses it (so the startup line can
# say how many entries are IGNORED) and still recovers a .bak, but nothing writes it and
# CS16_ModelHydrate no longer consults it -- otherwise "the server runs cs2" and "this
# player runs cs1.6" stay two different answers.
Check 'cs16: model table is legacy-read-only and every client follows the default' `
    ($cs16ModelText -match 'CS16_MODELS_PATH' -and $cs16ModelText -match 'CS16-CONFIG-BAD' -and `
     $cs16ModelText -match 'GetClientAuthId\(client,\s*AuthId_Steam2' -and `
     $cs16ModelText -match 'CS16-CONFIG-RESTORED-FROM-BAK' -and `
     $cs16ModelText -match 'CS16-CONFIG-RECOVERED-FROM-BAK' -and `
     $cs16ModelText -match 'CS16-MODELS-LEGACY' -and `
     $cs16ModelText -match 'CS16-MODEL-LEGACY-IGNORED' -and `
     ($cs16ModelText -notmatch 'bool CS16_ModelSaveAll\(') -and `
     ($cs16ModelText -match 'CS16-MODEL-SESSION') -and `
     ($cs16ModelText -notmatch 'coin flip'))
Check 'cs16: switch command is GENERIC, ROOT to target someone else' `
    ($cs16Text -match 'RegAdminCmd\("sm_cs2u_model",\s*CS16_Cmd_Model,\s*ADMFLAG_GENERIC' -and `
     $cs16ModelText -match 'ADMFLAG_ROOT')
Check 'cs16: state machine has all five states and a failsafe exit' `
    (((@('CS16_STATE_IDLE', 'CS16_STATE_REVOKING', 'CS16_STATE_VERIFYING', 'CS16_STATE_APPLYING', 'CS16_STATE_FAILSAFE') |
        Where-Object { $cs16ModelText -notmatch $_ }).Count -eq 0) -and
     ($cs16ModelText -match 'void CS16_Fail\('))
Check 'cs16: every switch writes a MODEL-SWITCH telemetry line' `
    (([regex]::Matches($cs16ModelText, 'MODEL-SWITCH')).Count -ge 2)
Check 'cs16: cs16 is refused while the physics layer is absent' `
    ($cs16ModelText -match 'CS16_PHYSICS_READY' -and $cs16ModelText -match 'not available in this build')
Check 'cs16: model state is visible from sm_cs2u_status' `
    ($statusText -match 'CS16_ModelStatus\(' -and $coreText -match 'CS2UE_PrintStatus\(client\)')
Check 'cs16: jump telemetry records distance, airtime and speeds' `
    (((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_physics.sp')) -match 'g_fCS16LastJumpLen\[client\]') -and `
     ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_physics.sp')) -match 'g_iCS16JumpAirTicks\[client\]') -and `
     ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_physics.sp')) -match 'GetClientAbsOrigin\(client, now\)'))
Check 'cs16: stats exposes the kz line' `
    ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement.sp')) -match '\[CS16\] kz client=%d')

# ---- 12b. layer registry (1.0.37, docs/49) -----------------------------------
# Until 1.0.37 "which layer is not running, and why" could only be inferred by
# reading a dozen unrelated status lines: "cs2movement_enable 0" and "the
# CheckParameters hook never armed" produced the same downstream symptom, and a
# failed signature looked like a switch that was off. src/cs2u_layers.sp is now
# the single answer, and its `needs` column is the contract the smx split has to
# preserve -- the load gate in cs2unified.sp refuses the WHOLE plugin without
# DHooks, while feel (netprop offsets) and management (menus/config) need none of
# it. That is the blast radius the split exists to remove, so it is pinned here
# rather than left to a document.
$layersText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layers.sp')
Check 'layers: registry covers all five layers plus a live denominator' `
    ((@('CS2U_LAYER_DHOOKS', 'CS2U_LAYER_FEEL', 'CS2U_LAYER_MOVEMENT', 'CS2U_LAYER_CS16',
        'CS2U_LAYER_MANAGEMENT', 'CS2U_LAYER_COUNT') |
        Where-Object { $layersText -notmatch $_ }).Count -eq 0)
Check 'layers: every layer declares its own dependency (split contract)' `
    (($layersText -match 'g_sLayerNeeds\[CS2U_LAYER_DHOOKS\],\s*CS2U_LAYER_NEEDS_LEN,\s*"none"') -and `
     ($layersText -match 'g_sLayerNeeds\[CS2U_LAYER_FEEL\],\s*CS2U_LAYER_NEEDS_LEN,\s*"gamedata"') -and `
     ($layersText -match 'g_sLayerNeeds\[CS2U_LAYER_MOVEMENT\],\s*CS2U_LAYER_NEEDS_LEN,\s*"dhooks"') -and `
     ($layersText -match 'g_sLayerNeeds\[CS2U_LAYER_CS16\],\s*CS2U_LAYER_NEEDS_LEN,\s*"dhooks"') -and `
     ($layersText -match 'g_sLayerNeeds\[CS2U_LAYER_MANAGEMENT\],\s*CS2U_LAYER_NEEDS_LEN,\s*"none"'))
Check 'layers: exactly two layers depend on DHooks (blast radius)' `
    (([regex]::Matches($layersText, 'CS2U_LAYER_NEEDS_LEN,\s*"dhooks"')).Count -eq 2)
Check 'layers: the why set is closed and machine-checkable' `
    ((@('cvar-off', 'dep-missing', 'hook-unarmed', 'signature', 'failsafe', 'inert',
        'config', 'unverified') |
        Where-Object { $layersText -notmatch ('"' + $_ + '"') }).Count -eq 0)
Check 'layers: three states, so "on but unproven" is expressible' `
    ($layersText -match 'CS2L_DEAD' -and $layersText -match 'CS2L_LIVE' -and `
     $layersText -match 'CS2L_DEGRADED')
Check 'core: status leads with the layer table' `
    ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')) -match 'CS2U_LayersRefresh\(\);\s*\r?\n\s*CS2U_LayersHead')
# docs\49 section 9: the boot line has to exist and has to come from the entry (not
# from a module that might not be compiled in).
# The name said "once" until 2026-12-11, which was wrong twice over: this gate checks
# that the entry holds ONE Refresh-then-Log PAIR (a structure), while at runtime a
# healthy boot prints the table THREE times -- once from OnPluginStart and once per
# arriving package, because OnLibraryAdded fires once per library (two packages).
# A reader took "once" as a runtime claim and went looking for a duplicate. The name
# now says what is actually checked; the runtime count is the trap recorded in
# docs\55 section 5 item 12.
Check 'entry: the boot path refreshes and logs the layer table in one place' `
    ($entryText -match 'CS2U_LayersRefresh\(\);\s*\r?\n\s*CS2U_LayersLog\(\)')

# ---- 12c. cs16 page (1.0.38, docs/50) ----------------------------------------
# The CS 1.6 model was a group on the movement page.  At runtime the two movement
# models are peers (exactly one writes per client per tick), so a group made the
# second model read as a subsection of the first.  Three things have to hold now:
# the page exists as a real context, its knobs collapse while the layer is dead
# (13 values that do nothing is the "switch on is not effect visible" trap), and
# an old menu.cfg that still lists act:model under order.move is migrated rather
# than rejected -- a rejection is fail-closed for the WHOLE file, which would
# silently revert an operator's custom order on upgrade.
$layoutText2   = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')
$sharedText2   = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_shared.sp')
$coreText2     = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_core.sp')
$menuCfgText   = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs2unified\menu.cfg')
Check 'cs16 page: the context exists and has an order key' `
    ($sharedText2 -match 'CS2U_CTX_CS16' -and $sharedText2 -match 'CS2U_CTX_COUNT\s+8' -and `
     $layoutText2 -match '"order\.cs16"' -and $layoutText2 -match 'StrEqual\(parts\[i\], "cs16", false\)')
Check 'cs16 page: it is routed, handled and reachable from the root' `
    ($menuText -match 'StrEqual\(ctx, "cs16"\)' -and `
     $menuText -match 'public int MenuHandler_Cs16\(' -and `
     $menuText -match '"nav:cs16"')
Check 'cs16 page: the knobs collapse while the layer is dead' `
    ($menuText -match 'CS2U_CTX_CS16 && !CS2U_LayerIsLive\(CS2U_LAYER_CS16\)' -and `
     $menuText -match 'CS2U_LayersLine\(CS2U_LAYER_CS16, line, sizeof\(line\)\)')
Check 'cs16 page: the gate row is never collapsed with the knobs' `
    ($layoutText2 -match 'if \(cs16Ctx && !CS2U_OrderHas\(ctx, "act:model"\)\)')
# A "known item, wrong page" must not reject the whole layout: that is fail-closed
# for every custom order in the file.  The migration has to sit inside the PARSE
# path -- the first version sat after the loop and never ran, because the parse had
# already returned false (measured on the bed 2026-12-11, MENU-CONFIG-FALLBACK
# reason=order.move: unknown item 'act:model').
Check 'layout: an old menu.cfg carrying act:model in order.move is migrated' `
    ($layoutText2 -match 'bool CS2U_OrderKeyRelocated\(' -and `
     $layoutText2 -match 'if \(CS2U_OrderKeyRelocated\(ctx, parts\[i\]\)\)' -and `
     $layoutText2 -match 'MENU-CFG-MIGRATE %s: item')
# Same class of bug as "an older menu.cfg cannot hide a new parameter", one level
# up: a visible.basic list written before the cs16 page existed cannot decide to
# hide it.  schema < 2 keeps the default; schema 2 (shipped from 1.0.38) is
# authoritative.  Measured on the bed: an upgraded server lost the row until this.
Check 'layout: an old visible.basic cannot hide the cs16 page' `
    ($layoutText2 -match 'if \(menuSchema < 2 && !StrEqual\(visible, CS2U_MENU_CFG_ABSENT\)\)' -and `
     $layoutText2 -match 'visible\.basic schema=%d -> cs16 keeps its default' -and `
     $menuCfgText -match '"schema"\s+"2"')
# 1.0.46 (docs\65 §7): the shipped file must order the cs16 page but must NOT carry
# the two retired master switches -- and, because every DEPLOYED file still carries
# them, the loader has to drop them instead of rejecting the layout (that direction is
# pinned separately by 'layout: a retired key is dropped, not rejected' below).
Check 'menu: the shipped menu.cfg orders the cs16 page without the retired switches' `
    ($menuCfgText -match '"order\.cs16"' -and `
     $menuCfgText -notmatch 'cvar:cs16movement_enable' -and `
     $menuCfgText -notmatch 'cvar:cs2movement_enable' -and `
     $menuCfgText -match 'visible\.basic".*cs16')

# docs\56 phase 3: the cs1.6 page must offer the layers that still work under that
# model and must NOT offer the ones that do not. Which is which is decided by the
# code path: SetupMove / CheckParameters / Friction run under either model, while
# the per-tick state machine does not (cs2unified routes a cs16 client to
# CS2UE_OnRunCmd, so CS2M_OnPlayerRunCmd never runs). Both directions are checked,
# because a future edit could satisfy the first half by pasting in the whole cs2
# page -- and then slid rows would sit on a page where they do nothing.
$orderCs16 = [regex]::Match($menuCfgText, '"order\.cs16"\s+"([^"]*)"').Groups[1].Value
Check 'cs16: the shared layers are reachable and the per-tick ones are not' `
    (($orderCs16 -match 'cs2movement_water_enable') -and `
     ($orderCs16 -match 'cs2movement_injury_speed') -and `
     ($orderCs16 -match 'cs2movement_engine_speed') -and `
     ($orderCs16 -notmatch 'crouch_slide') -and `
     ($orderCs16 -notmatch 'slide_tier')) `
    'order.cs16 must carry the SetupMove-chain layers and no per-tick ones'
Check 'core: the menu dump covers eight contexts' `
    ($coreText2 -match 'menu dump: 8 contexts')
# ---- 1.0.82 (docs\87): menu completeness / no stale order rows ---------------
# Every managed parameter must be explicitly ordered in the shipped menu.cfg (or
# represented by the root page's first row).  The built-in default / fallback must
# carry the same rows; the previously auto-appended strays (cs2u_bmode,
# crouch_slide_time, the six cs16 knobs) are pinned in the defaults, and the two
# retired cs16 keys are gone from the shipped file.
$menuCfgAllVals = [regex]::Matches($menuCfgText, '"order\.\w+"\s*"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
$menuCfgCvars = @(($menuCfgAllVals -join ',') -split ',' | ForEach-Object { $_.Trim() } |
    Where-Object { $_ -like 'cvar:*' } | ForEach-Object { $_.Substring(5) })
$rootRepresented = @('cs2u_movement_source')
$missingMenuCfg = @($managed | Where-Object { ($menuCfgCvars -notcontains $_) -and ($rootRepresented -notcontains $_) })
$menuDefaultsRequired = @(
    'CS2U_PushCvar(CS2U_CTX_FEEL, "cs2u_bmode")',
    'CS2U_PushCvar(CS2U_CTX_MOVE, "cs2movement_crouch_slide_time")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_duck_pop")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_duck_pop_mode")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_jump_buffer")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_jumpspeed")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_duck_slide")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_duck_air")',
    'CS2U_PushCvar(CS2U_CTX_CS16, "cs16movement_air_duck")'
)
$missingDefaults = @($menuDefaultsRequired | Where-Object { $layoutText -notmatch [regex]::Escape($_) })
Check 'menu: all 59 managed parameters are explicitly reachable from the menu' `
    (($missingMenuCfg.Count -eq 0) -and ($missingDefaults.Count -eq 0) -and `
     ($layoutText -match 'if \(moveCtx && StrEqual\(g_sParamCvar\[i\], "cs2u_movement_source", false\)\)') -and `
     ($layoutText -notmatch 'CS2U_PushCvar\(CS2U_CTX_MOVE, "cs2u_movement_source"\)') -and `
     ($layoutText -match 'CS2U_OrderEnsureAfter\(ctx, "act:model", "cvar:cs16movement_duck_pop"\)') -and `
     ($layoutText -match 'CS2U_OrderEnsureAfter\(ctx, "cvar:cs2movement_base_speed", "cvar:cs2movement_weapon_speed_mode"\)') -and `
     ($menuCfgText -notmatch 'cvar:cs16movement_default_model') -and `
     ($menuCfgText -notmatch 'cvar:cs16movement_engine_cap') -and `
     ($menuText -match 'StrEqual\(key, "cvar:cs2u_bmode"\)') -and `
     ($menuText -match '可选模型开关 / Optional model switches') -and `
     ($menuText -match '小跳与跳跃 / Duck pop & jump') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_edgefriction"[^\n]*\n\s*CS2U_ParamCand\(p, "1\.0"\)') -and `
     ($paramsText -match 'StrEqual\(g_sParamCand\[idx\]\[c\], value, false\)')) `
    ("missingCfg={0} missingDefaults={1}" -f $missingMenuCfg.Count, $missingDefaults.Count)

# ---- 12. cs1.6 physics layer (step 4 / P2) ---------------------------------
$cs16PhysText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_physics.sp')
# docs\56 section 5.1 promises the injury and water layers keep working under
# EITHER movement model.  For the cs2 model that held (they are inside
# CS2M_MoveEngineTarget).  The cs1.6 model never calls that function -- it derives
# its own target from the cs1.6 weapon table -- so until 1.0.45 an injured survivor
# walked at full weapon speed while the status page called the injury layer live.
# Pinned two ways: the shared layers are applied on the derived path, and they are
# NOT applied on the engine-adopted path (where m_flMaxspeed already carries them,
# so a second multiply would square the ratio).
Check 'cs16: the shared speed layers reach the cs1.6 target (injury / water)' `
    ($cs16PhysText -match '(?s)float CS16_BaseSpeed\(int client\).{0,600}CS2M_InjuryApply\(client, speed\)' -and `
     $cs16PhysText -match '(?s)float CS16_BaseSpeed\(int client\).{0,700}CS2M_WaterApply\(client, speed\)' -and `
     $cs16PhysText -match '(?s)float CS16_BaseSpeed\(int client\).{0,300}if \(!derived\)\s*\n?\s*return speed' -and `
     $cs16PhysText -match 'float CS16_BaseSpeedRaw\(int client, bool &derived\)')
# docs\61 P2: the duck-jump family is defined on the PLAYER's edge, so the model
# must not read the engine's FL_DUCKING for it (L4D2 flags a jump as ducking on its
# first tick, which is what forced cs16movement_air_standing in the first place).
$cs16MainText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement.sp')
Check 'cs16: duck intent is tracked from IN_DUCK, not from FL_DUCKING' `
    ($cs16PhysText -match 'void CS16_TrackDuckIntent\(int client, int buttons\)') -and `
    ($cs16PhysText -match 'CS16_TrackDuckIntent\(client, buttons\)') -and `
    ($cs16PhysText -match 'bool held = \(buttons & IN_DUCK\) != 0') -and `
    ($cs16PhysText -match '(?s)void CS16_TrackDuckIntent.{0,2000}m_nDuckTimeMsecs')

# m_nDuckTimeMsecs counts DOWN (measured: 940 after a 55 ms tap, 0 after a 1.2 s hold),
# so "finished" is a SMALL remaining value. Pinned because the first cut had it the
# other way round and read every tap as a finished duck -- which silently killed the
# whole count family while the gates stayed green.
Check 'cs16: a finished duck is judged by how long the key was held' `
    ($cs16PhysText -match 'int heldTicks = GetGameTickCount\(\) - g_iCS16DuckStartTick\[client\]') -and `
    ($cs16PhysText -match 'bool fullyDucked = \(heldMs >= fullMs\)') -and `
    ($cs16PhysText -match 'DUCK-REL client=%d held_ms=%d') -and `
    ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement.sp')) -match 'CreateConVar\("cs16movement_duck_full_ms", "400"')

# The lift moves the player's origin, so it is bounded by a trace and off by default.
Check 'cs16: the half-duck lift is bounded, off by default, and logged' `
    ($cs16PhysText -match 'void CS16_ApplyDuckLift\(int client\)') -and `
    ($cs16PhysText -match 'TR_TraceHullFilter\(from, to, mins, maxs') -and `
    ($cs16PhysText -match 'if \(TR_StartSolid\(\)\)') -and `
    ($cs16PhysText -match 'DUCK-SLIDE') -and `
    ($cs16PhysText -match 'SquareRoot\(2\.0 \* gravity \* lift\)') -and `
    ($cs16PhysText -notmatch '(?s)void CS16_ApplyDuckLift.{0,2600}TeleportEntity') -and `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_slide", "0"')
# The lift pays out at the jump: the detour is the only vertical write L4D2 keeps
# (an origin raise and a bare vz write were both measured being erased, docs\61).
Check 'cs16: the half-duck count pays out as a jump-impulse boost, once per release' `
    ($cs16PhysText -match 'DUCK-BOOST') -and `
    ($cs16PhysText -match 'CS16_DUCK_COUNT_WINDOW') -and `
    ($cs16PhysText -match '(?s)sinceRelease <= CS16_DUCK_COUNT_WINDOW.{0,1600}v1 = SquareRoot\(v0 \* v0 \+ 2\.0 \* g \* h\)') -and `
    ($cs16PhysText -match 'float boost = v1 - v0') -and `
    ($cs16PhysText -match 'g_iCS16DuckReleaseTick\[client\] = 0')
# The airborne half: a half-duck released in the air cannot lift (measured), so it is
# banked and paid at the next takeoff.  Pinned: the branch exists, it is bounded, and
# the jump detour spends the bank (height adds per count).
Check 'cs16: airborne duck counts are banked and spent at the next takeoff' `
    ($cs16PhysText -match 'bool onground = \(GetEntityFlags\(client\) & FL_ONGROUND\) != 0;') -and `
    ($cs16PhysText -match 'g_iCS16DuckAirCounts\[client\] < CS16_DUCK_AIR_MAX') -and `
    ($cs16PhysText -match 'DUCK-AIR-COUNT') -and `
    ($cs16PhysText -match 'float  h = hOne \* float\(counts\)') -and `
    ($cs16PhysText -match 'g_iCS16DuckAirSpent\[client\] \+= banked')
Check 'cs16: air duck target is opt-in and does not change the K1 default' `
    ($cs16PhysText -match 'GetConVarBool\(g_cvCS16AirDuck\)') -and `
    ($cs16PhysText -match 'airTarget = g_bCS16DuckHeld\[client\] \? \(base \* duckmult\) : base') -and `
    ($cs16MainText -match 'CreateConVar\("cs16movement_air_duck", "0"')

Check 'cs16: exactly one movement writer per tick (dispatch branches)' `
    ($entryTextEnv -match 'if \(CS2UE_ShouldTakeOver\(client\)\)' -and `
     $entryTextEnv -match 'CS2UE_OnRunCmd\(client' -and `
     $entryTextEnv -match 'else\s*(\r?\n\s*)moveResult = CS2UE_OnPlayerRunCmd')
Check 'cs16: feel layer still runs for a cs1.6 client' `
    ($entryTextEnv -match 'if \(CS2U_ShouldRunFeel\(client\)\)' -and `
     $entryTextEnv -match 'feel layers (above still run|still run)') `
    "1.0.39 moved movement first; feel must still be CALLED for cs16 clients, only later"
Check 'cs16: write path is PostThink, hooked and unhooked per client' `
    ($cs16Text -match 'SDKHook\(client, SDKHook_PostThink, CS16_OnPostThink\)' -and `
     $cs16Text -match 'SDKUnhook\(client, SDKHook_PostThink, CS16_OnPostThink\)')
Check 'cs16: jump impulse comes from player_jump, not a per-tick write' `
    ($cs16Text -match 'HookEvent\("player_jump", CS16_Event_PlayerJump' -and `
     $cs16PhysText -match 'vel\[2\] = GetConVarFloat\(g_cvCS16JumpSpeed\)')
Check 'cs16: duck multiplier is applied to the target speed' `
    ($cs16PhysText -match 'GetConVarFloat\(g_cvCS16DuckMult\)' -and `
     $cs16PhysText -match 'ducked \? duckmult : 1\.0')
Check 'cs16: air accelerate caps the wish speed but budgets on the uncapped one' `
    ($cs16PhysText -match 'capped > aircap' -and `
     $cs16PhysText -match 'GetConVarFloat\(g_cvCS16AirAccel\) \* dt \* wishspeed')
Check 'cs16: switch verifies the property readback before applying' `
    ($cs16ModelText -match 'verify m_flMaxspeed')
Check 'cs16: physics cvars are all registered' `
    (((@('cs16movement_accelerate', 'cs16movement_airaccelerate', 'cs16movement_aircap',
         'cs16movement_friction', 'cs16movement_stopspeed', 'cs16movement_maxvelocity',
         'cs16movement_jumpspeed', 'cs16movement_duckmult', 'cs16movement_weapons_enable') |
        Where-Object { $cs16Text -notmatch ('CreateConVar\("' + [regex]::Escape($_) + '"') }).Count -eq 0))
$relMatch = [regex]::Match($entryTextEnv, '#define\s+CS2U_VERSION\s+"([^"]+)"')
$relVer = ''
if ($relMatch.Success) { $relVer = $relMatch.Groups[1].Value }
$chgAll = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'CHANGELOG.md')
Check 'release: CS2U_VERSION has a matching CHANGELOG section' `
    ($relVer -ne '' -and $chgAll.Contains(("[{0}]" -f $relVer))) $relVer

# ---- 12b. cs1.6 measurement channel (1.0.21) -------------------------------
Check 'cs16: target resolution handles #userid before FindTarget' `
    ($cs16Text -match 'int CS16_ResolvePlayer\(int client, const char\[\] who\)' -and `
     $cs16Text -match 'GetClientOfUserId\(uid\)' -and `
     $cs16Text -match 'FindTarget\(client, who, false, false\)' -and `
     $cs16ModelText -match 'CS16_ResolvePlayer\(client, who\)')
Check 'cs16: stats reports the takeover reason' `
    ($cs16Text -match 'CS16_TakeoverReason\(i, reason' -and `
     $cs16PhysText -match 'void CS16_TakeoverReason\(int client, char\[\] buf, int maxlen\)' -and `
     $cs16PhysText -match 'model-not-cs16' -and $cs16PhysText -match 'not-survivor')

# ---- 13. cs1.6 weapon table + engine cap decoupling (step 4 / P3) -----------
Check 'cs16: engine ceiling is a per-player cvar, not a global sv_* write' `
    ($cs16Text -match 'CreateConVar\("cs16movement_engine_cap",\s*"1000' -and `
     $cs16PhysText -match 'SetEntPropFloat\(client, Prop_Data, "m_flMaxspeed", engineMax\)')
Check 'cs16: acceleration budget stays the weapon speed' `
    ($cs16PhysText -match 'CS16_Accelerate\(vel, wish, target, dt\)' -and `
     $cs16PhysText -match 'CS16_AirAccelerate\(vel, wish, g_bCS16Moving\[client\] \? airTarget : 0\.0, dt\)' -and `
     $cs16PhysText -match 'float airTarget = \(airStanding\) \? base : target;')
Check 'cs16: ground movement is rebuilt from last tick, not layered on the engine' `
    ($cs16PhysText -match 'g_fCS16LastVel\[client\]\[0\]' -and `
     $cs16PhysText -match 'CS16_Friction\(vel, dt' -and `
     ($cs16PhysText -notmatch 'CS16_FrictionDelta'))
Check 'cs16: edge friction is a per-player multiplier with a counted branch' `
    ($cs16PhysText -match 'float CS16_EdgeMultiplier\(int client, const float wish\[3\]\)' -and `
     $cs16PhysText -match 'TR_TraceRayFilter\(ahead, down' -and `
     $cs16PhysText -match 'g_iCS16EdgeTicks\[client\]\+\+' -and `
     $cs16PhysText -match 'CS16_Friction\(vel, dt, edge\)')
# docs\39 §4.4: the two frequencies are separate switches.  Physics is once per
# game tick; a second call in the same tick may only re-assert the model state
# (it must NOT integrate again, which is what the dedup experiment did).
Check 'cs16: integration runs once per game tick and a repeat call only re-asserts' `
    ($cs16PhysText -match 'g_iCS16LastPhysTick\[client\] == tickNow' -and `
     $cs16PhysText -match 'g_iCS16RepeatTicks\[client\]\+\+' -and `
     $cs16PhysText -match 'hold\[0\] = g_fCS16Want\[client\]\[0\]' -and `
     $cs16PhysText -match 'hold\[1\] = g_fCS16Want\[client\]\[1\]')
# The 175 -> 191 u regression came from DROPPING the call, not from deduping it:
# a tick with no call has to be integrated over, so sum(dt) keeps pace with the
# wall clock.
Check 'cs16: a skipped tick is paid for with a dt multiplier, not dropped' `
    ($cs16PhysText -match 'gap = tickNow - g_iCS16LastPhysTick\[client\]' -and `
     $cs16PhysText -match 'float dt = GetTickInterval\(\) \* float\(gap\)' -and `
     $cs16PhysText -match 'g_iCS16GapTicks\[client\]\+\+')
# docs\39 §4.3: the per-usercmd writer (the FullWalkMove pre-hook) writes the
# value that belongs to ITS tick, and falls back to last tick's only when the
# engine step arrives before the model's own think.
Check 'cs16: the pre-hook writes the current tick model value when it has one' `
    ($cs16PhysText -match 'g_iCS16WantTick\[client\] == GetGameTickCount\(\)' -and `
     $cs16PhysText -match 'float vx = srcX \* gain' -and `
     $cs16PhysText -match 'g_iCS16PreFreshWrites\+\+')
Check 'cs16: weapon table is loaded per classname with a soft fail' `
    ($cs16Text -match 'CS16_WEAPONS_PATH' -and $cs16Text -match 'CS16-WEAPONS-BAD' -and `
     $cs16Text -match 'GetClientWeapon\(client, cls')
Check 'cs16: shipped weapon table exists and is keyed by classname' `
    ((Test-Path (Join-Path $ProjectRoot 'configs\cs16movement_weapons.cfg')) -and `
     ((Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'configs\cs16movement_weapons.cfg')) -match '"weapon_melee"\s+"250"'))

# ---- 14. cs1.6 model in the managed table + menu (step 4 / P4) -------------
$cs16Params = [regex]::Matches($paramsText, 'CS2U_ParamAdd\("(cs16movement_[a-z_]+)"') | ForEach-Object { $_.Groups[1].Value }
# 1.0.47 (docs\65): the local-assists page added three more cs16movement_* rows
# (duck_slide / duck_air / air_duck).  They live in the cs16 package but they are NOT
# model parameters -- this check is about the thirteen MODEL knobs, so the three are
# subtracted by name instead of loosening the count (a loosened count would stop
# noticing the next accidental cs16movement_* parameter).
# docs\71: the subtract list is now the four ASSISTS (both scopes).  They live in the
# cs16 package -- they are cs16 ConVars -- but they are not model knobs.
# The three 1.0.47 KZ switches are NOT in this list any more: docs\71 moved them back
# to PARAM_GROUP_CS16 (they are model knobs), which is why the model count went 14 -> 17.
$cs16LocalSwitches = @('cs16movement_bhop_hold', 'cs16movement_duck_pop_hold',
                       'cs16movement_bhop_auto', 'cs16movement_duck_pop_auto')
$cs16ModelParams = @($cs16Params | Where-Object { $cs16LocalSwitches -notcontains $_ })
# 1.0.46 (docs\65 §7): 13 -> 12.  cs16movement_enable left the managed table (the
# movement source owns it), so the MODEL knobs are the remaining twelve.
# 1.0.46 (docs\65 §9): 12 -> 11 (the default model is derived from the source).
Check 'cs16: 16 model parameters are managed' ($cs16ModelParams.Count -eq 16) ($cs16ModelParams -join ', ')
Check 'cs16: every model parameter uses its own group' `
    (([regex]::Matches($paramsText, 'CS2U_ParamAdd\("cs16movement_[a-z_]+"[^\n]*PARAM_GROUP_CS16')).Count -eq 16)
Check 'menu: model row cycles three models and persists' `
    ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_menu.sp')) -match 'void CS2U_ActionModel\(' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_menu.sp')) -match 'CS2UE_ModelSwitch\(client, next, true\)')
# Strengthened 2026-12-10 (docs\38 section 8): presence of the push is not enough.
# The movement page carries 26 stored keys + 14 appended managed parameters + 3
# code-owned act rows = 43; at CS2U_MAX_ORDER 40 the cap silently dropped act:model
# and the cs1.6 model row never rendered. A capacity term keeps that from coming back
# without adding a check (the count stays put on purpose).
Check 'layout: model row and cs16 knobs sit on their own page (1.0.38)' `
    ((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')) -match 'CS2U_PushAct\(CS2U_CTX_CS16, "model"\)' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')) -notmatch 'CS2U_PushAct\(CS2U_CTX_MOVE, "model"\)' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_layout.sp')) -match 'PARAM_GROUP_CS16' -and `
     ([regex]::Match((Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_shared.sp')), 'CS2U_MAX_ORDER\s+(\d+)').Groups[1].Value -as [int]) -ge 48) `
    "CS2U_MAX_ORDER must leave room for every appended key (26 stored + 14 params + 3 acts = 43)"
# ---- 15. 1.0.23 audit invariants -------------------------------------------
# Each one pins a fix that is easy to lose in a later refactor.
$entryText  = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2unified.sp')
$menuText   = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs2u_menu.sp')
$physText   = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_physics.sp')
$cs16Text   = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement.sp')
$modelText  = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_model.sp')
$sharedText = Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'cs16movement_shared.sp')
$pkgText    = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tools\package.ps1')
$genText    = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tools\gen_menu_auth.ps1')
$ciText     = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tools\ci.ps1')

Check 'cs2u: disconnect forgets the aim-sync answer' `
    ($menuText -match 'void CS2U_BmodeForgetClient\(' -and $entryText -match 'CS2U_BmodeForgetClient\(client\);')

# 1.0.47 (docs\65): the threshold drops 5 -> 4 for a real reason -- the vanilla page's
# hand-written select handler was deleted with the page, and the local page uses the
# shared dispatcher (which gates once, in CS2U_HandleSelect).  Every remaining
# hand-written select entry still gates; the count is a floor, not a goal.
Check 'cs2u: the master switch gates an already-open menu' `
    ($menuText -match 'bool CS2U_MenuEnabled\(' -and `
     ([regex]::Matches($menuText, 'CS2U_MenuEnabled\(client\)')).Count -ge 4)

# Extended 2026-12-10 (review P1-4): the friction pre-hook used to map the pointer to
# a slot by scanning MaxClients with IsClientInGame + GetEntityAddress on every tick
# and for every player. It must now go through the cached resolver, and that resolver
# must keep the integer-only fast path (the native fallback is allowed exactly once, as
# the repair pass).
Check 'cs16: the stale velocity cache is dropped on every state change' `
    ($physText -match 'void CS16_ClearLastVelocity\(' -and `
     ([regex]::Matches($physText + $cs16Text, 'CS16_ClearLastVelocity\(')).Count -ge 4 -and `
     $physText -match 'stock int CS16_ClientFromPlayerAddress\(' -and `
     $physText -match 'int client = CS16_ClientFromPlayerAddress\(pPlayer\)' -and `
     ([regex]::Matches($physText, 'g_iCS16PlayerAddr\[i\]\s*==\s*want')).Count -ge 1 -and `
     ([regex]::Matches($physText, 'GetEntityAddress\(')).Count -le 2)`

# 1.0.46 (docs\65 §9): nothing is persisted, so "what runs" and "what is stored"
# cannot disagree -- the rollback this check used to demand does not exist because the
# write does not exist.  What must hold now: a switch is SESSION-scoped and says so.
# 1.0.46 (docs\65 §9): the movement source is the POLICY for the model too, so it must
# write cs16movement_default_model -- and it must win LAST.  Two orderings exist and both
# had to be replayed, because the file was winning over the source on each of them:
#   * `sm plugins reload`  -> CS2U_ScheduleStartupPersist() (no map change, no timer)
#   * map change           -> OnConfigsExecuted -> Timer_UApplyPersisted (0.5 s later)
# Measured 2026-12-12 14:18/14:19: source=2 reported default=cs2 after a reload until
# both replays existed.  The write also has to be PERSISTED, or the next boot restores
# the old value and the drift comes straight back.
Check 'movement: the source owns the default model and replays after settings land' `
    ($coreSrcText -match 'void CS2U_SourceSetModel\(int want\)' -and `
     ($coreSrcText -match '(?s)void CS2U_SourceSetModel.{0,1400}SetConVarInt\(model, want\)') -and `
     ($coreSrcText -match '(?s)void CS2U_ScheduleStartupPersist\(\).{0,2400}CS2U_ApplyMovementSource') -and `
     ($coreSrcText -match '(?s)public Action Timer_UApplyPersisted.{0,2400}CS2U_ApplyMovementSource') -and `
     ($coreSrcText -match 'SOURCE-MODEL')) `
    'the source stopped writing/owning the default model, or a replay point went missing'

Check 'cs16: a model switch is session-scoped and writes nothing' `
    ($modelText -match 'CS16-MODEL-SESSION' -and `
     ($modelText -notmatch 'bool CS16_ModelSaveAll\(') -and `
     ($modelText -notmatch '(?s)bool CS16_ModelSwitch\(.{0,1400}g_hCS16Table\.SetValue') -and `
     $menuText -match '仅本次会话')

Check 'cs16: forcewish ticks are bounded by the command' `
    ($sharedText -match '#define CS16_FORCEWISH_MAX_TICKS' -and $cs16Text -match 'ticks > CS16_FORCEWISH_MAX_TICKS')

Check 'cs16: jumpspeed cvar states it is inert' `
    ($cs16Text -match 'UNVERIFIED AND CURRENTLY INERT')

Check 'package: manual tree ships the cs1.6 weapon table' `
    ($pkgText -match "cs16movement_weapons\.cfg")

# docs\54 stage D step 9: the three plugins ship as a SET.  A release that lists
# one or two of them is not a smaller release, it is a broken one -- cs2unified.smx
# no longer contains the engine sources it used to carry, so the missing file is
# the layer.  Four tools have to agree, which is the point of checking all four.
$pkgTool = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'package.ps1')
$depTool = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'deploy.ps1')
$ciTool  = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'ci.ps1')
$bldTool = Get-Content -Raw -Encoding UTF8 (Join-Path $PSScriptRoot 'build.ps1')
Check 'package: the release ships three plugins as a set' `
    (($pkgTool -match "plugins\\cs2feel\.smx") -and `
     ($pkgTool -match 'smx_feel_sha256') -and `
     ($depTool -match 'Install-File \$smxFeel') -and `
     ($ciTool  -match 'cs2feel\.smx') -and `
     (([regex]::Matches($bldTool, "Name = 'cs2")).Count -eq 3)) `
    ("package=" + [bool]($pkgTool -match "plugins\\cs2feel\.smx") + " deploy=" + [bool]($depTool -match 'Install-File \$smxFeel') + " ci=" + [bool]($ciTool -match 'cs2feel\.smx') + " buildTargets=" + ([regex]::Matches($bldTool, "Name = 'cs2")).Count)

Check 'package: raw captures are excluded unless -WithEvidence' `
    ($pkgText -match '\[switch\]\$WithEvidence' -and $pkgText.Contains('foreach ($private in') -and `
     $pkgText.Contains('evidence') -and $pkgText.Contains('Remove-Item -LiteralPath $p'))

Check 'gen_menu_auth: an existing auth block is replaced, not appended' `
    ($genText -match 'REPLACE existing auth section')

Check 'ci: child stdout/stderr are drained concurrently' `
    ($ciText -match 'ReadToEndAsync')

# A suite that hardcodes the managed-parameter count silently rots on every bump
# (water/weapons said 39 while the plugin reported 52).
$suiteText = (@(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'tests') -Filter '*_runtime.ps1' -File) |
    ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }) -join "`n"
Check 'tests: managed_params count is derived from the source, not hardcoded' `
    ($suiteText -ne '' -and -not ($suiteText -match 'managed_params=\d'))

# Same rot, different constant: two suites asserted a literal plugin version
# ('plugin reports 1.0.20', 'unified loads 1.0.19') and had been false since the
# next release.  The version must come from src/cs2unified.sp.
$hardVersionTests = @()
foreach ($t in @(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'tests') -Filter '*.ps1' -File)) {
    # Only assertion lines count: the file headers legitimately say things like
    # "CS2Unified 1.0.12+" to record when the suite was introduced.
    # The pattern also has to catch the escaped form a real assertion uses
    # ('== CS2Unified 1\.0\.20 =='), which a plain 'CS2Unified 1.0.20' misses.
    $hits = @(Get-Content -Encoding UTF8 $t.FullName | Where-Object {
        $_ -match 'Add-TestCheck' -and ($_ -match 'CS2Unified 1\\?\.0\\?\.\d+' -or $_ -match 'LOAD version=1\\?\.0\\?\.\d+')
    })
    if ($hits.Count -gt 0) { $hardVersionTests += $t.Name }
}
Check 'tests: no suite hardcodes the plugin version' `
    ($hardVersionTests.Count -eq 0) ($hardVersionTests -join ', ')

# 1.0.23 hotfix: CS16_OnPluginStart() must run BEFORE CS2U_OnPluginStart(),
# because the unified layer validates every persisted setting against its ConVar
# and the thirteen cs16movement_* ConVars are created by the former.  With the
# order reversed, the first config containing a cs16 key was rejected whole
# (CONFIG-ERROR -> recover from .bak) and every other setting was dropped.
# 1.0.42 (stage C): the ordering guarantee now holds BETWEEN plugins. The
# package creates the cs16movement_ ConVars in its own OnPluginStart; the
# unified layer validates against them in CS2U_OnPluginStart. The mechanism is
# SourceMod's alphabetical autoload ("cs2movement" < "cs2unified") -- pinned in
# the deploy gate, not checkable from source text alone.
Check 'cs16: ConVars are created by the package, read by the unified layer' `
    (($pkgEntryCode0 -match '(?s)CS2M_OnPluginStart\(\);\s*CS16_OnPluginStart\(\)') -and `
     ($unifiedCode0 -match 'CS2U_OnPluginStart\(\)') -and `
     (-not ($unifiedCode0 -match 'CS16_OnPluginStart\(\)')))

# One unusable parameter must not cost the whole file.
# Extended 2026-12-10: skipping the *read* is not enough. CS2U_ParamRaw answers
# "MISSING" for an unregistered ConVar, and that sentinel used to be captured into
# the persist table and written to disk; once the ConVar came back it was a
# registered ConVar with a non-value, which rejected the whole settings section
# (and, through CapturePersisted, the whole table on apply). The four write/read
# touchpoints are pinned here.
Check 'config: a setting whose ConVar is unregistered is skipped, not fatal' `
    ($allText -match 'CONFIG-SKIP-SETTING' -and `
     $allText -match 'if \(FindConVar\(g_sParamCvar\[i\]\) == null\)' -and `
     $allText -match 'bool CS2U_ParamExists\(' -and `
     $allText -match 'CONFIG-SKIP-MISSING-SENTINEL' -and `
     ([regex]::Matches($allText, 'StrEqual\(value, "MISSING"\)').Count -ge 2) -and `
     ($allText -match '(?s)CS2U_CapturePersisted\(\).{0,400}CS2U_ParamExists'))

# Late-load path: OnConfigsExecuted never fires for such a plugin, so the
# persisted table needs an apply that does not depend on it.
Check 'config: the persisted table is applied even on a late-loaded plugin' `
    ($allText -match 'CS2U_ScheduleStartupPersist\(\)' -and `
     $allText -match 'PERSIST-STARTUP')

# 2026-12-11 (docs\54 D2): the APPLY path made the same "unregistered ConVar"
# decision as the load path above, and made the wrong one -- it counted the key
# as an invalid VALUE and refused the whole table, so a missing engine package
# also stopped the 15 feel/management settings from being applied.  Both halves
# are pinned: the skip (new) and the all-or-nothing reject for a genuinely bad
# value (unchanged -- the fix is not "stop rejecting").
Check 'config: an unregistered ConVar is skipped on apply, not treated as a bad value' `
    ($allText -match 'PERSIST-SKIP-UNREGISTERED' -and `
     $allText -match '(?s)int CS2U_ApplyPersistedSettings\(\).{0,1600}FindConVar\(g_sParamCvar\[i\]\) == null' -and `
     $allText -match '(?s)int CS2U_ApplyPersistedSettings\(\).{0,2400}PERSIST-REJECT')

# D3 used to pin the probe/commit agreement for PRESET entries (a preset whose
# owner plugin was absent had to survive both passes).  Presets are gone, so that
# pair of passes is gone.  The risk it defended against has NOT gone, though: an
# UPGRADED server's file still carries a `presets` block, and a loader that
# rejects or chokes on that block would throw away every setting which survived it.
# So the gate is re-pointed at the compatibility property, and at the log line that
# makes the drop visible instead of silent.
Check 'config: a file that still carries the old presets block loads and says so' `
    ($allText -match 'CONFIG-LEGACY-PRESETS' -and `
     $codeText -match '(?s)bool CS2U_ConfigLoad\(bool initial.{0,4000}hasPresets' -and `
     ($codeText -notmatch 'active_preset') -and `
     ($codeText -notmatch 'g_sActivePreset')) `
    'a legacy presets block must be reported and ignored, never read'

# 1.0.46 (docs\56 phase 2b-2, the bookkeeping half): the snapshot sm_cs2u_rollback
# restores has to be taken by the EDIT path.  It used to be taken only by preset
# application, which phase 2a made unreachable -- so the command answered "no
# snapshot yet" forever.  Both halves are pinned: the edit path snapshots, and the
# apply loop does not (otherwise every changelevel would move the undo point to
# "state before this map" and the operator's last edit could not be recovered).
# Same class as the bmode gap: a POLICY managed parameter must fan out from the
# console path too, or "one switch" is only true for mouse clicks.
Check 'menu: setting the movement source from the console applies it' `
    ($allText -match '(?s)public Action Cmd_Set.{0,4000}CS2U_ApplyMovementSource\(CS2U_CvInt\("cs2u_movement_source"\)\)')
Check 'rollback: an operator edit snapshots first' `
    ($allText -match '(?s)bool CS2U_ParamSet\(int idx.{0,600}CS2U_MaybeSnapshot\(\)' -and `
     $allText -match '(?s)void CS2U_MaybeSnapshot\(\).{0,400}CS2U_Snapshot\(\)')
Check 'rollback: re-applying the file and rollback itself do not move the snapshot' `
    ($allText -match '(?s)int CS2U_ApplyPersistedSettings\(\).{0,2400}g_bSnapSuppressed = true' -and `
     $allText -match '(?s)bool CS2U_Rollback\(char\[\] msg.{0,900}g_bSnapSuppressed = true')

# D4: a package that loads AFTER this plugin must get the same apply the boot
# path gives it.  OnLibraryAdded is the only forward that fires in that case --
# on a normal boot the package registers its library before this plugin exists.
# The window is 3000 characters on purpose: the forward carries a long measured
# explanation (two bed sessions changed its rule), and a window tuned to the
# comment-free version went red on the comment, not on the code.  This is the
# D17 fragility in one line -- stage 3 replaces the shape gates with a generated
# contract table.
Check 'split: a late package gets the boot apply again' `
    ($allText -match '(?s)void OnLibraryAdded.{0,3000}CS2U_EngineLinkCatchUp\(\)' -and `
     $allText -match 'PERSIST-LATE' -and `
     $allText -match 'ENGINE-LINK-CATCHUP')

# ---- 16. P3: the client half must prove its input before it records --------
# docs\26 G5/P3.  These assert the *shape* of the proof, because the thing that
# kept failing was not the physics but a script that recorded a number after
# sending keys nobody had verified.  Behaviour still needs a live client
# (docs\26 P3 acceptance); this keeps the proof from being quietly dropped.
$p3Driver = Join-Path $ProjectRoot 'tests\_cs16_client.ps1'
$p3Text = if (Test-Path $p3Driver) { Get-Content -Raw -Encoding UTF8 $p3Driver } else { '' }
Check 'p3: the client driver exists' ($p3Text -ne '') $p3Driver

Check 'p3: input must move the anchor before a case runs' `
    ($p3Text -match 'input\.reach' -and $p3Text -match '\$MoveThreshold' -and `
     $p3Text -match 'sm_cs16_reset')

Check 'p3: a jump and a crouch are receipts too, not assumptions' `
    ($p3Text -match 'input\.jump' -and $p3Text -match 'input\.duck' -and `
     $p3Text -match 'duck=1')

Check 'p3: a failed receipt is BLOCKED with its own exit code' `
    ($p3Text -match 'BlockedReasons' -and $p3Text -match 'exit 3')

Check 'p3: the window is a fixed apply count and is audited from the tick rate' `
    ($p3Text -match '\$WindowApplies' -and $p3Text -match 'tickrate:' -and `
     $p3Text -match 'SPEED line')

Check 'p3: the driver re-points the bed from console.log before probing' `
    ($p3Text -match 'Update-DsHostFromLog')

Check 'p3: expected values are parameters, so a re-baseline is visible' `
    ($p3Text -match '\[double\]\$K2Gain' -and $p3Text -match '\[double\]\$K9Peak' -and `
     $p3Text -match '\[double\]\$K1Ratio')

# The record side: quantities carry expected/tolerance/unit (R1) and BLOCKED is
# a verdict of its own, not a flavour of FAIL (section 5).
$harnessText = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tests\lib\ds_harness.ps1')
Check 'harness: a quantity check derives its own verdict' `
    ($harnessText -match 'function Add-TestQuantity' -and $harnessText -match "ValidateSet\('abs', 'ge', 'le'\)" -and `
     $harnessText -match 'expected  = \$Expected')

Check 'harness: BLOCKED is a first-class verdict, not a failed suite' `
    ($harnessText -match '\$verdict = ''BLOCKED''' -and $harnessText -match 'blocked   = \(\$verdict -eq ''BLOCKED''\)')

# 2026-12-08: one dropped `env apply` round trip made six env checks read as a
# feature bug, because that setup step was fire-and-forget.  The suite must read
# its own writes back; a regression here would re-open the same silent failure.
$envSuiteText = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tests\env_runtime.ps1')
Check 'env suite: setup writes are verified, not assumed' `
    ($envSuiteText -match 'function Set-AndVerify' -and $envSuiteText -match 'function Invoke-EnvAdapt64' -and `
     $envSuiteText -notmatch 'sm_cs2u_env apply"\) \| Out-Null')

# ---- 17. K8: the edge multiplier must stay measurable (1.0.26) -------------
# docs\05 12.4 parked K8 on "no CS 1.6 reference client".  The measurement that
# does not need one reads the multiplier as it is applied, per tick, while a
# forcewish window is armed.  The telemetry must stay gated (a normal server may
# never write per-tick lines) and the probe must keep solving rather than
# asserting the cvar's value back at itself.
Check 'cs16: the per-tick trace exists and is gated by forcewish + debug' `
    ($cs16PhysText -match 'bool forced = \(g_iCS16ForceTicks\[client\] > 0\)' -and `
     $cs16PhysText -match 'if \(forced && g_cvCS16Debug != null' -and `
     $cs16PhysText -match 'LogToFile\("cs16_trace\.log",\s*\r?\n?\s*"FTICK client=%d n=%d tk=%d speed=%\.2f edge=%\.2f')
Check 'cs16: the applied multiplier reaches the friction call unchanged' `
    ($cs16PhysText -match 'float edge = 1\.0;' -and `
     $cs16PhysText -match 'edge = CS16_EdgeMultiplier\(client, wish\);' -and `
     $cs16PhysText -match 'CS16_Friction\(vel, dt, edge\);')

$k8Text = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tests\_cs16_k8_edge.ps1')
Check 'k8: the probe solves the multiplier from per-tick drops, not from the cvar' `
    ($k8Text -match 'function Measure-Multiplier' -and $k8Text -match 'FTICK client=' -and `
     $k8Text -match 'stopspeed' -and $k8Text -match 'K8 ratio: run A / run B' -and `
     $k8Text -match 'sm_cvar cs16movement_edgefriction 1')
Check 'k8: no ledge is BLOCKED, not a number' `
    ($k8Text -match 'no-ledge' -and $k8Text -match 'BlockedReasons' -and $k8Text -match 'exit 3')

# ---- 18. K4: the jump impulse rewrite (1.0.27, ADR-4 amendment) ------------
# docs\20 §11 located the engine write (0x102D61BC inside FUN_102D6080).  These
# checks keep the four properties that make the detour safe rather than the
# address itself: a shipped signature, a post-only hook, the module's own gate,
# and a rewrite that only fires on the engine's own impulse.
$gdJump = Join-Path $ProjectRoot 'gamedata\cs16movement.txt'
$gdJumpText = if (Test-Path $gdJump) { Get-Content -Raw -Encoding UTF8 $gdJump } else { '' }
Check 'k4: the jump signature ships in its own gamedata file' `
    ($gdJumpText -match 'CS16_JumpImpulse' -and $gdJumpText -match '\\x55\\x8B\\xEC\\x83\\xEC\\x10\\x56\\x8B\\xF1' -and `
     (Select-String -Path (Join-Path $ProjectRoot 'tools\deploy.ps1') -Pattern "cs16movement\.txt" -Quiet))

Check 'k4: the detour is post-only and can fail closed' `
    ($cs16PhysText -match 'DHookCreateDetour\(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Address\)' -and `
     $cs16PhysText -match 'DHookSetFromConf\(g_hCS16JumpDetour, conf, SDKConf_Signature, "CS16_JumpImpulse"\)' -and `
     $cs16PhysText -match 'DHookEnableDetour\(g_hCS16JumpDetour, true, CS16_OnJumpImpulsePost\)' -and `
     $cs16PhysText -match 'g_hCS16JumpDetour = null;')

Check 'k4: the rewrite is gated by the module, not by the cvar alone' `
    ($cs16PhysText -match 'if \(!CS16_ShouldTakeOver\(client\)\)' -and `
     $cs16ModelText -match 'g_cvCS16Enable == null \|\| !GetConVarBool\(g_cvCS16Enable\)' -and `
     $cs16ModelText -match 'bool CS16_ModelAvailable\(\)')

# The first discriminator (vz == the engine's 301.98 +- 1.5) never fired: the
# engine keeps working inside the function after its write, so a post hook sees
# 243.54, not 301.98 (measured 2026-12-08).  The gate is now "upward speed above
# 200", which only a jump produces (water jump stores 100/80, everything else is
# gravity going down).
Check 'k4: only a jump is rewritten' `
    ($cs16PhysText -match 'if \(vz < 200\.0\)' -and `
     $cs16PhysText -match 'StoreToAddress\(vzAddr, view_as<int>\(impulse \* scale\), NumberType_Int32\)' -and `
     $cs16PhysText -match 'g_iCS16JumpSkipped\+\+')

Check 'k4: the impulse is a live cvar with the CS 1.6 default' `
    ($cs16Text -match 'CreateConVar\("cs16movement_jump_impulse", "268\.328156"')

# ---- docs\73 stage 1: the jump function is reachable from gamedata -----------
# GameConfGetAddress reads the gamedata *Addresses* section and never Signatures,
# which is why the listen-host impulse fallback logged "signature CS16_JumpImpulse
# did not resolve" (2026-12-12 22:02) while DHooks kept resolving the same bytes.
# These checks pin what makes the fix real rather than lucky: an Addresses entry
# that names the shipped signature, a resolver that asks for that entry, the byte
# order measured on both builds, a command that answers the question by hand, and
# the band the write refuses to leave.
Check 'addr: the jump function has a gamedata Addresses entry over the shipped signature' `
    ($gdJumpText -match '"Addresses"' -and `
     $gdJumpText -match '"CS16_JumpImpulse_Addr"\s*\{[^}]*"signature"\s*"CS16_JumpImpulse"' -and `
     $cs16MainText -match 'GameConfGetAddress\(conf, "CS16_JumpImpulse_Addr"\)')

Check 'addr: the height constant is written little-endian on both halves (low word at +0)' `
    ($cs16MainText -match 'void CS16_JumpHeightEncode\(float height, int &hiWord, int &loWord\)' -and `
     $cs16MainText -match 'hiWord = \(expField << 20\) \| hiP;' -and `
     $cs16MainText -match 'StoreToAddress\(g_aJumpHConst, lo, NumberType_Int32\);' -and `
     $cs16MainText -match 'StoreToAddress\(g_aJumpHConst \+ view_as<Address>\(4\), hi, NumberType_Int32\);' -and `
     $cs16MainText -match '#define CS16_JUMP_HEIGHT_STOCK 57\.0' -and `
     $cs16MainText -match 'CS16_JumpHeightWrite\(CS16_JUMP_HEIGHT_STOCK\);')

# 2^32 does not survive a SourcePawn float literal slot: the first live run on the
# owner's client (2026-12-12 22:23:24) read the stock 57.0 constant as "NaN", because
# the decode's second term was float(0) * (1.0 / 4294967296.0) = 0 * inf.  The low
# word is assembled from two 16-bit halves now, and no 2^32 literal may come back.
Check 'addr: the double halves never go through a 2^32 float literal' `
    ($cs16MainText -notmatch 'RoundToNearest\(fr \* 4294967296\.0\)' -and `
     $cs16MainText -match 'int   lo16 = RoundToFloor\(r \* 65536\.0\);' -and `
     $cs16MainText -match 'float\(mant >>> 1\) \* \(1\.0 / 1073741824\.0\)')

# NaN compares false with everything, so `v < 32 || v >= 64` lets it through while
# `!(v >= 32 && v < 64)` does not.  The band is the whole safety property of this
# patch (it is what proves the address holds a jump height), so both the scan and the
# write have to be NaN-proof.
Check 'addr: the [32,64) band refuses NaN, in the scan and in the apply' `
    ($cs16MainText -match 'if \(!\(v >= 32\.0 && v < 64\.0\)\)' -and `
     $cs16MainText -match 'if \(!\(h >= 32\.0 && h < 64\.0\)\)' -and `
     $cs16MainText -match 'outside the verified band \[32,64\); nothing written')

# A process-global double outlives a hook handle: unloading the plugin has to put the
# stock value back, otherwise the next load saves OUR value as its restore point.
Check 'addr: the height constant is restored when the plugin unloads' `
    ($cs16PhysText -match '(?s)void CS16_ShutdownHooks\(\)\s*\{.{0,900}?CS16_JumpHeightApply\(false\);')

# ---- docs\73 stage 4: the pop's tier without a jump detour -------------------
# The pop's lift used to exist only inside the jump-function detour.  On a host where that
# detour cannot be installed the tier is now delivered by arming the jump-height constant
# for exactly one command.  These checks pin the four properties that make that safe: the
# two channels are mutually exclusive, the window closes on the next command, the arm
# refuses nonsense heights, and the identity band that proves the address is untouched.
Check 'pop tier: the detour and the constant window are mutually exclusive' `
    ($cs16MainText -match 'void CS16_PopConstArm\(int client = 0\)' -and `
     $cs16MainText -match 'if \(g_hCS16JumpDetour != null\)\s*\r?\n\s*return;' -and `
     ([regex]::Matches($cs16PhysText, 'CS16_PopConstArm\(client\);').Count -eq 2))

Check 'pop tier: the window is one command wide and closes before anything else runs' `
    ($cs16MainText -match 'g_iJumpHPopBackTick = GetGameTickCount\(\) \+ 1;' -and `
     $cs16MainText -match 'CS16_JumpHeightWrite\(back\);' -and `
     $cs16MainText -match 'POP-CONST revert h=%\.2f vz=%\.2f tk=%d' -and `
     $cs16PhysText -match 'g_bCS16JumpArmed\[client\] = false;\s*\r?\n\s*\r?\n\s*/\* docs\\73 stage 4' )

# The tick clock stops when the world is paused: the first live run armed 0.79 and left it
# there for 40 s because the client sat in its menu.  A wall-clock deadline is the only
# thing that still fires in that state.
Check 'pop tier: the window closes on wall clock too, not only on the tick clock' `
    ($cs16MainText -match 'g_iJumpHPopArmWall  = GetTime\(\);' -and `
     $cs16MainText -match 'bool wallDue = \(g_iJumpHPopArmWall > 0\) && \(\(GetTime\(\) - g_iJumpHPopArmWall\) >= 2\);' -and `
     $cs16MainText -match 'if \(!tickDue && !wallDue\)')

Check 'pop tier: the arm refuses anything outside [0,64) and logs it' `
    ($cs16MainText -match 'if \(!\(height >= 0\.0 && height < 64\.0\)\)' -and `
     $cs16MainText -match 'pop height %\.2f is outside \[0,64\); nothing armed')

Check 'pop tier: the arm reports what it wrote, and the revert reports the engine vz' `
    ($cs16MainText -match 'POP-CONST wrote h=%\.3f readback=%\.3f hi=%x lo=%x' -and `
     $cs16MainText -match 'LoadFromAddress\(g_aJumpHConst \+ view_as<Address>\(4\), NumberType_Int32\)' -and `
     $cs16MainText -match 'POP-CONST revert h=%\.2f vz=%\.2f tk=%d' -and `
     $cs16PhysText -match 'CS16_JumpHeightRestoreTick\(client\);')

# The armed height IS the arc on this host (apex = max(17.4, armed); measured sweep
# 18/20/37/40 -> 17.97/19.99/36.99/39.99), while the detour's velocity form adds the
# un-crouch on top.  So the channel compensates by the same CS16_POP_NATIVE constant, and
# the two tiers land on the bed's numbers (17.4 vs 17.83, 35.2 vs ~35.1).
# ---- docs\73 stage 5: D5 -- the landing edge the engine actually acts on ------
# The engine only jumps on a 0 -> 1 IN_JUMP edge, so a held key alone does nothing.
# The delivery is therefore TWO commands: the first clears the bit, the second sets it,
# and both must run after the fake-key injection so a held key cannot erase the release.
# Measured on the listen host 2026-12-12 23:08 with a fake held key: five consecutive
# BHOP-ARM -> TAKEOFF segments, each landing 34 ticks apart.
Check 'd5: the landing delivery is a real 0 -> 1 edge, in two commands' `
    ($cs16PhysText -match 'g_iCS16BhopEdge\[client\] = 2;' -and `
     $cs16PhysText -match 'else if \(g_iCS16BhopEdge\[client\] == 2\)\s*\r?\n\s*\{\s*\r?\n\s*buttons &= ~IN_JUMP;' -and `
     $cs16PhysText -match 'g_iCS16BhopEdge\[client\] = 1;' -and `
     $cs16PhysText -match 'buttons \|= IN_JUMP;\s*\r?\n\s*g_bCS16BufferJump\[client\] = true;\s*\r?\n\s*g_iCS16BhopEdge\[client\] = 0;' -and `
     $cs16PhysText -match 'BHOP-HOLD client=%d tk=%d src=%d')

# ---- docs\73 stage 6: the listen-host suite is part of the chain ------------
# The four stages of docs\73 were verified by hand.  A machine-checkable version has to
# judge the LAST log line (the log accumulates a whole day), take its values in the frame
# that matched, use a floor for the chain length, and say BLOCKED instead of inventing a
# number when the client is not there.
$localSuitePath = Join-Path $ProjectRoot 'tests\local_host_suite.ps1'
$localSuiteText = if (Test-Path $localSuitePath) { Get-Content -Raw -Encoding UTF8 $localSuitePath } else { '' }
$doc26File = Get-ChildItem (Join-Path $ProjectRoot 'docs') -Filter '26_*.md' | Select-Object -First 1
$doc26Text = if ($doc26File) { Get-Content -Raw -Encoding UTF8 $doc26File.FullName } else { '' }

Check 'local: the optional listen-host suite exists' `
    ($localSuiteText -match 'New-TestSuite -Name ''local_host''' -and `
     $localSuiteText -match 'Complete-TestSuite' -and `
     $localSuiteText -match 'BlockedReasons' -and `
     $localSuiteText -match 'exit 3')

$bhopSuitePath = Join-Path $ProjectRoot 'tests\local_host_bhop_human.ps1'
$bhopSuiteText = if (Test-Path $bhopSuitePath) { Get-Content -Raw -Encoding UTF8 $bhopSuitePath } else { '' }
$harnessText   = Get-Content -Raw -Encoding UTF8 (Join-Path $ProjectRoot 'tests\lib\ds_harness.ps1')

# ---- docs\73 stage 5, the human half --------------------------------------
# The server cannot inject MOVE (docs\66 §5.4.4), so "hold space and run" is a human
# round.  What makes it a measurement instead of a feeling: the landing speed per segment
# comes from the trace (BHOP-ARM spd=), the chain is a floor, and a run with no TAKEOFF at
# all is BLOCKED rather than a failure -- the input may simply never have arrived.
Check 'd5-human: the landing speed per segment is in the trace' `
    ($cs16PhysText -match 'BHOP-ARM client=%d tk=%d mv=%d spd=%\.1f' -and `
     $cs16PhysText -match 'BHOP-ARM now carries spd' -or `
     $cs16PhysText -match 'HORIZONTAL speed carried into the landing')

Check 'd5-human: the human suite judges segments, delivery, speed and decay' `
    ($bhopSuiteText -match 'New-TestSuite -Name ''local_host_bhop''' -and `
     $bhopSuiteText -match 'the human chain reaches N segments' -and `
     $bhopSuiteText -match 'every armed landing is delivered as a takeoff' -and `
     $bhopSuiteText -match 'the chain keeps its landing speed' -and `
     $bhopSuiteText -match 'the chain does not decay from first landing to last' -and `
     $bhopSuiteText -match 'no TAKEOFF inside the \$WindowSec s window')

Check 'local: the record gets its env facts from the client logs, not from RCON' `
    ($harnessText -match 'function Set-HostEnvFacts' -and `
     $harnessText -match '\(map "' -and `
     $harnessText -match 'hz=\(\\d\+\)' -and `
     $harnessText -match 'client logs \(no RCON on a listen host\)' -and `
     $localSuiteText -match 'Set-HostEnvFacts -ClientDir \$ClientDir' -and `
     $bhopSuiteText  -match 'Set-HostEnvFacts -ClientDir \$ClientDir')

$speedSuitePath = Join-Path $ProjectRoot 'tests\local_host_speed.ps1'
$speedSuiteText = if (Test-Path $speedSuitePath) { Get-Content -Raw -Encoding UTF8 $speedSuitePath } else { '' }

# ---- docs\73 §8.7: the movement rows a machine can judge --------------------
# The numbers were NOT readable: LICENCE-WRITE / ENGINE-SPEED / WEAPON-TABLE are
# PrintToServer only (0 hits in the SM log).  `sm_cs16_stats log` is what makes them
# readable, and the suite has to gate on `held=` (a crouch shorter than the typing gap
# reads the standing value) and must not claim the knob moves a target an adopted engine
# base owns.
Check 'speed: the stats dump can be written to the trace for a suite to read' `
    ($cs16MainText -match 'void CS16_StatsEmit\(int client, bool toLog, const char\[\] fmt, any \.\.\.\)' -and `
     $cs16MainText -match 'VFormat\(buf, sizeof\(buf\), fmt, 4\)' -and `
     $cs16MainText -match 'LogToFile\("cs16_trace\.log", "STATS %s", buf\)' -and `
     $cs16MainText -match 'StrEqual\(arg, "log", false\)')

Check 'speed: the dump says where the target came from and how often a cap was refused' `
    ($cs16MainText -match 'base=%\.1f derived=%d capref=%d sust=%d,%d wpn=%s' -and `
     $cs16MainText -match 'CS16_BaseSpeedRaw\(i, derivedBase\)' -and `
     $cs16PhysText -match 'bool crouchCapped = \(engineProp > 1\.0\) && \(g_fCS16Base\[client\] > 1\.0\)' -and `
     $sharedText -match 'int g_iCS16BaseCapRefused = 0;')

Check 'speed: the dump can also be driven by a timer, for runs that need the console shut' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_stats_every", "0"' -and `
     $cs16MainText -match 'public Action CS16_StatsTimer\(Handle timer\)' -and `
     $cs16MainText -match 'CS16_StatsDump\(0, true, false\);' -and `
     $cs16MainText -match 'CreateTimer\(1\.0, CS16_StatsTimer, _, TIMER_REPEAT\)')

Check 'friction: the sustain layer reports its own writes and standing rejections' `
    ($cs16MainText -match 'sust=%d,%d wpn=%s' -and `
     $cs16MainText -match 'g_iSustainWrites, g_iSustainReject\[8\]' -and `
     (Get-Content -Raw -Encoding UTF8 (Join-Path $SrcDir 'movement\cs2movement_move.sp')) -match 'g_iSustainWrites\+\+;')

Check 'speed: the crouch row is only judged while the crouch is actually held' `
    ($speedSuiteText -match 'the crouch injection is actually held while reading' -and `
     $speedSuiteText -match 'sm_cs16_fakeduck 400' -and `
     $speedSuiteText -match 'the crouch target is base \* duckmult \(CheckParameters\)')

Check 'speed: the suite asserts precedence instead of pretending the knob wins' `
    ($speedSuiteText -match 'an adopted engine base outranks cs16movement_maxvelocity' -and `
     $speedSuiteText -match 'with the weapon table on, the base IS table-derived' -and `
     $speedSuiteText -match 'rows_pending')

Check 'local: the suite judges the last site line, not "did it ever fail"' `
    ($localSuiteText -match 'Select-Object -Last 1' -and `
     $localSuiteText -match 'jump_const: \(jump function at\|signature \.\* did not resolve\)')

Check 'local: the suite takes values in the frame that matched (never via \$Matches)' `
    ($localSuiteText -match 'function Get-LastValue' -and `
     $localSuiteText -match '\[regex\]::Match\(\$hit, \$Pattern\)' -and `
     $localSuiteText -notmatch '\$Matches\[')

Check 'local: the chain length is a floor and the pop tiers carry bands' `
    ($localSuiteText -match '''ge'' \$\("arms=\$arms takeoffs=\$takeoffs"\)' -and `
     $localSuiteText -match '\[double\]\$PopTier0Tol = 1\.0' -and `
     $localSuiteText -match '\[double\]\$PopTier1Tol = 2\.0')

Check 'd5: the arm sits at the landing tick and needs the key that is being held' `
    ($cs16PhysText -match 'bool bhopAll  = \(bhopAutoSw \|\| bhopHoldSw\) && \(g_iCS16Buttons\[client\] & IN_JUMP\) != 0;' -and `
     $cs16PhysText -match 'BHOP-ARM client=%d tk=%d mv=%d' -and `
     $cs16PhysText -match 'bool stillHeld = \(g_iCS16Buttons\[client\] & IN_JUMP\) != 0;')

Check 'pop tier: the armed height compensates the un-crouch so both hosts agree' `
    ($cs16MainText -match 'else if \(directLift\)' -and `
     $cs16MainText -match 'extraH = hPop;' -and `
     $cs16MainText -match 'apex = max\(17\.4, armed\)')

Check 'pop tier: the pop tick reports the engine vz and the jump scale it used' `
    ($cs16MainText -match 'void CS16_PopConstProbe\(int client\)' -and `
     $cs16MainText -match 'POP-CONST probe vz=%\.2f scale=%\.3f armed=%\.3f tk=%d' -and `
     $cs16MainText -match 'LoadFromAddress\(player \+ view_as<Address>\(0x2180\), NumberType_Int32\)' -and `
     $cs16MainText -match 'LoadFromAddress\(holder \+ view_as<Address>\(0x48\), NumberType_Int32\)' -and `
     $cs16PhysText -match 'g_iCS16PostCalls\[client\]\+\+;\s*\r?\n\s*\r?\n\s*/\* docs\\73 §6\.3')

Check 'pop tier: the encoder covers any normal double, not just the identity band' `
    ($cs16MainText -match 'while \(m >= 2\.0\) \{ m /= 2\.0; e\+\+; \}' -and `
     $cs16MainText -match 'while \(m < 1\.0\)  \{ m \*= 2\.0; e--; \}' -and `
     $cs16MainText -match 'int expField = 1023 \+ e;' -and `
     $cs16MainText -match 'if \(expField == 0 \|\| expField == 0x7FF\)')

Check 'addr: the resolver is observable from the console (sm_cs16_addr)' `
    ($cs16MainText -match 'RegAdminCmd\("sm_cs16_addr", CS16_Cmd_Addr, ADMFLAG_ROOT' -and `
     $cs16MainText -match 'public Action CS16_Cmd_Addr\(int client, int args\)' -and `
     $cs16MainText -match 'strcopy\(entry, sizeof\(entry\), "CS16_JumpImpulse_Addr"\)' -and `
     $cs16MainText -match 'GameConfGetAddress reads the Addresses section, not Signatures')

# The distance check lives in the client driver: the plugin records the jump,
# the driver folds the ballistic prediction for the actual drop, and a window
# that never saw a landing is BLOCKED instead of becoming a model verdict.
Check 'k4: the driver measures distance, not just the impulse' `
    ($p3Text -match "'K4' \{" -and $p3Text -match 'K4 distance \(dz-corrected ballistic\)' -and `
     $p3Text -match 'no-jump-record' -and $p3Text -match 'K4 takeoff impulse \(post-gravity\)')

# ---- P0-1: the punch write site (docs\41 section 8) -------------------------
# cs2feel_recoil used to write m_vecPunchAngle through a bare 0x1AB4 literal: the
# only write in the tree with neither a gamedata entry nor any verification.  The
# offset is not in doubt (docs\38 read it out of three instructions), but nothing
# would notice a build that moved the field.  m_vecPunchAngle is a real netprop, so
# the fix is not another hardcoded number: the offset comes from gamedata AND is
# cross-checked against the engine's own datamap, with the netprop as the fallback
# channel.  These two checks pin the four properties that make that true -- the
# declaration, the single write/read path, the cross-check with a soft failure, and
# the deliberate choice to keep a bad offset NON-fatal (the field is recoverable).
$feelDir      = Join-Path $SrcDir 'feel'
$recoilText   = Get-Content -Raw -Encoding UTF8 (Join-Path $feelDir 'cs2feel_recoil.sp')
$ballText     = Get-Content -Raw -Encoding UTF8 (Join-Path $feelDir 'cs2feel_ballistics.sp')
$feelCoreText = Get-Content -Raw -Encoding UTF8 (Join-Path $feelDir 'cs2feel_core.sp')
$gdFeelPath   = Join-Path $ProjectRoot 'gamedata\l4d2_cs2feel.txt'
$gdFeelText   = if (Test-Path $gdFeelPath) { Get-Content -Raw -Encoding UTF8 $gdFeelPath } else { '' }

Check 'feel: the punch offset is declared in gamedata, not a bare literal' `
    ($gdFeelText -match '"CS2Feel::PunchAngleOffset"' -and $gdFeelText -match '"windows"\s+"6836"' -and `
     $recoilText -match '#define CS2F_PUNCH_OFFSET_EXPECTED\s+6836' -and `
     $recoilText -notmatch 'CS2F_PUNCH_OFFSET(?!\w)' -and `
     $ballText -notmatch 'CS2F_PUNCH_OFFSET(?!\w)')

# The cross-check is what makes the declaration safe: equal -> raw channel, unequal
# -> follow the engine, absent -> raw with a log word.  Exactly one raw write and one
# raw read may remain (both inside the helpers), otherwise a call site escaped the
# rewrite while the build still passed.
Check 'feel: the punch site is cross-checked against the netprop and fails soft' `
    ($recoilText -match 'FindSendPropInfo\("CBasePlayer", "m_vecPunchAngle"\)' -and `
     $recoilText -match 'SetEntPropVector\(client, Prop_Send, "m_vecPunchAngle", vec\)' -and `
     $recoilText -match 'PUNCH-SITE-VERIFIED' -and $recoilText -match 'PUNCH-SITE-MISMATCH' -and `
     $recoilText -match 'PUNCH-SITE-MISSING' -and `
     ([regex]::Matches($recoilText, 'SetEntDataVector\(client').Count -eq 1) -and `
     ([regex]::Matches($recoilText, 'GetEntDataVector\(client').Count -eq 1) -and `
     ([regex]::Matches($recoilText, 'CS2F_PunchReady\(\)').Count -eq 2) -and `
     $ballText -match 'CS2F_PunchRead\(client, punch\)' -and `
     ([regex]::Matches($ballText, 'CS2F_PunchReady\(\)').Count -eq 1) -and `
     $feelCoreText -match 'CS2Feel::PunchAngleOffset' -and `
     $feelCoreText -match 'PUNCH-OFFSET-UNEXPECTED' -and `
     $feelCoreText -match 'PUNCH-SITE-NOENTRY' -and `
     $feelCoreText -match 'CS2F_PunchSiteReset\(\)' -and `
     $feelCoreText -match 'PUNCHSITE site=%d offset=%d netprop=%d')

# ---- P1-2: the SetupMove cap resolves its own client ------------------------
# It used to sweep every slot on every call (O(N^2) per tick) because the player
# looked unreachable: the old note said "DHooks cannot expose this detour's stack
# arguments". Measured 2026-12-10 night: that note came from a callback declared
# (int pThis, DHookParam) on a ThisPointer_Ignore detour, i.e. the handle was read
# from the wrong place. With ThisPointer_Address, DHookGetParam(hParams, 1) is the
# CBasePlayer* (log: ENGINE-SETUPMOVE-ARG). [this+4] is NOT the player on
# CPlayerMove -- the first attempt of this patch assumed it and the bed answered
# ENGINE-SETUPMOVE-SCAN -- so it stays only as a second chance, with the full sweep
# as the last resort. Both fallbacks must remain: a build that breaks the argument
# contract has to get slower, not silently stop capping.
Check 'movement: the SetupMove cap resolves its own client (P1-2)' `
    ($moveText -match 'public MRESReturn CS2M_MoveOnEngineSetupMove\(Address pThis, DHookParam hParams\)' -and `
     $moveText -match 'g_hEngineSpeedDetour = DHookCreateDetour\(Address_Null, CallConv_THISCALL, ReturnType_Void, ThisPointer_Address\)' -and `
     $moveText -match 'DHookGetParam\(hParams, 1\)' -and `
     $moveText -notmatch 'CS2M_MoveOnEngineSetupMove\(int pThis' -and `
     $moveText -match 'ENGINE-SETUPMOVE-ARG' -and `
     $moveText -match 'ENGINE-SETUPMOVE-SELF' -and `
     $moveText -match 'ENGINE-SETUPMOVE-SCAN' -and `
     $moveText -match 'for \(int i = lo; i <= hi; i\+\+\)' -and `
     ([regex]::Matches($moveText, 'for \(int i = lo; i <= hi; i\+\+\)').Count -eq 1) -and `
     # P1-2b coverage sweep (measured 2026-12-11): narrowing the loop to `self` is NOT
     # the same set as the old sweep -- clients whose own SetupMove never runs (bots
     # standing still) lost their write, 85 instead of 240, until one full sweep every
     # 64 calls restored it. Without this clause a future edit could quietly drop the
     # sweep and reproduce exactly that, with no test failing.
     $moveText -match 'g_iEngineSpeedHits & 0x3F')

# ---- P1-2 fixture: the write site must record (slot, value) -------------------
# The acceptance for "the callback resolved the RIGHT player" cannot read the per-slot
# mfs_after that cs2movement_debug prints: the engine recomputes m_flMaxspeed on each
# client's own tick, so that field sampled 85 for a standing bot on one block and 240
# on the next, from the same build. What is stable is the write itself, so this pins
# the record and the command that builds the fixture (two clients, different ceilings).
Check 'movement: the licence write records slot and value (P1-2 fixture)' `
    ($allText -match 'RegAdminCmd\("sm_cs2u_licence"' -and `
     $moveText -match 'LICENCE-WRITE slot=%d value=' -and `
     $moveText -match 'g_flSpeedLicence\[i\] > 0\.0')

# ---- P1-13: the cs1.6 layer has a teardown ---------------------------------
# cs2movement has shut its detours down since 0.4.x; the cs1.6 layer installed two
# detours plus twelve slot probes and never released them, so a plugin unload left
# engine function pointers patched and leaned on DHooks to unwind them. Twelve
# DHookDisableDetour calls, one per probe, is the count that proves the switch
# mirrors the install switch -- a missing case would be a silent leak.
Check 'cs16: every detour and probe has a teardown (P1-13)' `
    ($cs16PhysText -match 'void CS16_ShutdownHooks\(\)' -and `
     ([regex]::Matches($cs16PhysText, 'DHookDisableDetour\(g_hVtProbe\[i\], true, CS16_Vt\d+\)').Count -eq 12) -and `
     $cs16PhysText -match 'DHookDisableDetour\(g_hCS16JumpDetour, true, CS16_OnJumpImpulsePost\)' -and `
     $cs16PhysText -match 'DHookDisableDetour\(g_hCS16FricDetour, false, CS16_OnFrictionPre\)' -and `
     $cs16PhysText -match 'g_bVtProbeInstalled = false;' -and `
     $pkgEntryCode0 -match 'CS16_ShutdownHooks\(\);' -and `
     $allText -match 'CS16-SHUTDOWN')

# ---- P-A (docs\62 section 3): the vertical probe is an instrument ----------
# The point of P-A is that every previous lift wrote the ENTITY and was erased,
# while the MOVE's own fields are consumed. So the gate holds four things: the
# probe writes the move's offsets (not an entity prop), it defaults to 0, it
# arms per client instead of firing on its own, and it logs both the write and
# the OUTCOME -- a probe that only logs its intent proves nothing.
$iFricHook = $cs16PhysText.IndexOf('public MRESReturn CS16_OnFrictionPre')
$iLiftCall = $cs16PhysText.IndexOf('CS16_MvLiftTick(pThis);')
Check 'cs16: the P-A lift writes the MOVE and measures its own outcome' `
    ($cs16PhysText -match 'stock void CS16_MvLiftTick\(Address pThis\)' -and `
     $cs16PhysText -match '#define CS16_MV_ORIGIN_Z 0xA4' -and `
     $cs16PhysText -match '#define CS16_MV_VEL_Z\s+0x48' -and `
     $cs16PhysText -match 'MVLIFT-FIRE' -and `
     $cs16PhysText -match 'MVLIFT-AFTER' -and `
     $cs16PhysText -match 'CS16_StoreF\(view_as<Address>\(mv\), CS16_MV_ORIGIN_Z' -and `
     $cs16PhysText -match 'CS16_StoreF\(view_as<Address>\(mv\), CS16_MV_VEL_Z' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_mv_lift", "0"' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_mv_lift_h", "18.0"' -and `
     $cs16MainText -match 'RegAdminCmd\("sm_cs16_mvlift"' -and `
     $cs16PhysText -match 'g_iMvLiftArmed\[client\] <= 0' -and `
     ($iFricHook -ge 0 -and $iLiftCall -gt $iFricHook -and ($iLiftCall - $iFricHook) -lt 700))

# ---- B-1 (docs\66 section 5): the injected button is the question ----------
# Whether the engine acts on a command button the server ORs in is measured, not
# read. What the gate can hold is that the instrument is honest: the injection
# defaults off, it is armed per client, it happens BEFORE anything reads
# `buttons` (so a success is indistinguishable from a real press), and it logs
# the raw bit field both ways -- "the bit survived" is not "the engine acted".
$iArmClear = $cs16PhysText.IndexOf('g_bCS16JumpArmed[client] = false;')
$iFakeInj  = $cs16PhysText.IndexOf('g_iCS16FakeJump[client] > 0')
$iWishBuild = $cs16PhysText.IndexOf('if ((buttons & IN_FORWARD) != 0)')
Check 'cs16: the B-1 injected IN_JUMP is off by default, armed per client, and logged' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_fakejump", "0"' -and `
     $cs16MainText -match 'RegAdminCmd\("sm_cs16_fakejump"' -and `
     $cs16PhysText -match 'buttons \|= IN_JUMP;' -and `
     $cs16PhysText -match 'FAKEJUMP client=%d tk=%d before=0x%X after=0x%X' -and `
     $cs16PhysText -match 'g_iCS16FakeJump\[client\]--;' -and `
     ($iArmClear -ge 0 -and $iFakeInj -gt $iArmClear -and $iWishBuild -gt $iFakeInj))

# ---- P-B (docs\66): the duck pop is a lift, not a jump ----------------------
# The whole technique rests on TWO properties that must both hold in code:
#   1. the takeoff is delivered through the jump detour (the only vertical write
#      this engine consumes) with an impulse solved from the height, not the jump;
#   2. it is NOT booked as a jump -- no record is opened, and its landing does not
#      publish the previous jump's numbers.
# A gate that only checked (1) would pass a build that quietly reclassifies every
# crouch tap as a jump, which is exactly the mistake docs\61 made.
$iFakeDuck = $cs16PhysText.IndexOf('g_iCS16FakeDuck[client]--;')
$iPopTrack = $cs16PhysText.IndexOf('CS16_TrackDuckIntent(client, buttons);')
$iPopArm   = $cs16PhysText.IndexOf('g_bCS16PopJump[client] = true;')
$iPopBook  = $cs16PhysText.IndexOf('g_bCS16JumpPending[client] = true;')
Check 'cs16: a duck pop is delivered as a lift and never booked as a jump (P-B)' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_pop", "0"' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_h", "18.0"' -and `
     $cs16PhysText -match 'g_bCS16PopRequest\[client\] = true;' -and `
     $cs16PhysText -match 'buttons \|= IN_JUMP;' -and `
     $cs16PhysText -match 'if \(!g_bCS16PopJump\[client\]\)\s*\r?\n\s*g_bCS16JumpPending\[client\] = true;' -and `
     $cs16PhysText -match 'float impulsePop = SquareRoot\(2\.0 \* gAcc \* extraH\)' -and `
     $cs16PhysText -match 'float extraH = velMode \? hPop : \(directLift \? \(hPop - CS16_POP_NATIVE\) : \(hPop - nativeCredit\)\);' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_pop_native", "0\.0"' -and `
     $cs16PhysText -match 'if \(g_bCS16PopAir\[client\]\)' -and `
     $cs16PhysText -match 'POP-REQ' -and $cs16PhysText -match 'POP-ARM' -and `
     $cs16PhysText -match 'POP-JUMP' -and $cs16PhysText -match 'POP-LAND' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_fakeduck", "0"' -and `
     $cs16MainText -match 'RegAdminCmd\("sm_cs16_fakeduck"' -and `
     $cs16PhysText -match 'FAKEDUCK client=%d tk=%d left=%d' -and `
     ($iPopTrack -ge 0 -and $iPopArm -gt $iPopTrack -and $iPopBook -gt $iPopArm -and `
      $iFakeDuck -ge 0 -and $iFakeDuck -lt $iPopTrack))



# ---- P-C (docs\66 section 5.3): the in-air duck is an instrument -----------
# Its measured answer is ZERO effect on the apex, so the gate's job is to keep
# it honest rather than to make it work: off by default, only ever pressed while
# airborne, exactly once per air phase (the first version re-pressed inside one
# flight), and both edges logged so the next round can re-read the answer.
# docs\73 §8.12: "off by default" was never actually asserted -- the press only
# looked at the pop's air flag and the cvar merely picked the delay, so a build
# with 0 still pressed (measured 2026-12-13 01:07: three pops, three presses).
# The last two terms are that assertion.
Check 'cs16: the P-C in-air duck is off by default and presses once per air phase' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_air", "0"' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_air_ticks", "4"' -and `
     $cs16PhysText -match 'g_bCS16PopAirDucked\[client\]' -and `
     $cs16PhysText -match '\(GetEntityFlags\(client\) & FL_ONGROUND\) == 0\)' -and `
     $cs16PhysText -match 'POP-AIR-PRESS' -and `
     $cs16PhysText -match 'POP-AIR-REL' -and `
     $cs16PhysText -match 'bool\s+popAirOn = \(g_cvCS16DuckPopAir != null\) && GetConVarBool\(g_cvCS16DuckPopAir\);' -and `
     $cs16PhysText -match 'if \(popAirOn && g_bCS16PopAir\[client\]' -and `
     $sharedText -match 'bool\s+g_bCS16PopAirDucked\[MAXPLAYERS \+ 1\];')


# ---- CJ / DCJ / MCJ (docs\62 section 1.5): the count, not the height --------
# The authority defines these names by the number of GROUND duck pops before the
# takeoff (UQJumpstats counts "ducks"), so the gate has to hold three things: a
# pop EXTENDS the run, the takeoff CONSUMES it, and a stale run is dropped
# instead of being inherited by an unrelated jump. A build that only carried a
# total counter would look identical in the log and be wrong.
Check 'cs16: CJ/DCJ/MCJ are counted as ground ducks per takeoff (docs 62 1.5)' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_count_window", "2\.0"' -and `
     $cs16PhysText -match 'g_iCS16DuckRun\[client\]\+\+;' -and `
     $cs16PhysText -match 'int ducks = CS16_ConsumeDuckRun\(client\);' -and `
     $cs16PhysText -match 'g_iCS16JumpDucks\[client\] = ducks;' -and `
     $cs16PhysText -match 'stock int CS16_ConsumeDuckRun\(int client\)' -and `
     $cs16PhysText -match 'DUCK-COUNT-STALE' -and `
     $cs16PhysText -match 'stock int CS16_DuckCountKind\(int ducks\)' -and `
     $cs16PhysText -match 'case 1:\s+strcopy\(buf, maxlen, "CJ"\);' -and `
     $cs16PhysText -match 'case 2:\s+strcopy\(buf, maxlen, "DCJ"\);' -and `
     $cs16PhysText -match 'case 3:\s+strcopy\(buf, maxlen, "MCJ"\);' -and `
     $cs16PhysText -match 'TAKEOFF client=%d z=%.1f vz=%.2f ducks=%d kind=%s' -and `
     $cs16MainText -match 'jumps=%d ducks=%d kind=%s bhop=%s' -and `
     $sharedText -match 'int\s+g_iCS16DuckRun\[MAXPLAYERS \+ 1\];')


# ---- P-E follow-up (docs\66 §5.4.4): the IN_FORWARD primitive --------------
# It was built to test whether the ENGINE can be driven horizontally without a
# keyboard.  Measured answer: it cannot, because a fake client's movement comes
# from the NextBot AI, not from the command's buttons -- IN_JUMP works (B-1
# proved it) while IN_FORWARD does nothing (dsp=0.00 on the known c3m1 bench
# line).  So the gate keeps the instrument honest and OFF: a default-on build
# would silently steer every player.
Check 'cs16: the P-E IN_FORWARD primitive is off by default and logged' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_fakemove", "0"' -and `
     $cs16MainText -match 'RegAdminCmd\("sm_cs16_fakemove"' -and `
     $cs16PhysText -match 'buttons \|= IN_FORWARD;' -and `
     $cs16PhysText -match 'FAKEMOVE client=%d tk=%d left=%d' -and `
     $cs16PhysText -match 'g_iCS16FakeMove\[client\]--;' -and `
     $sharedText -match 'int\s+g_iCS16FakeMove\[MAXPLAYERS \+ 1\];')


# ---- POP-MODE + P-D (docs\66 §5.6): two pops, and the landing that P-D owes -
# Mode 0 keeps the acceptance-tested 18 u displacement pop; mode 1 is the CS 1.6
# shape (~37 u, 0.52 s airtime) and, because "not a jump" is the whole point,
# also skips ground friction on the tick a pop lands.  The gate holds three
# things that are easy to lose: the switch is MANAGED (so it appears on the
# cs1.6 page instead of being an sm_cvar secret), mode 0 is unaffected, and the
# friction skip is scoped to mode 1 + a pop landing (ordinary jumps and falls
# must keep their friction).
Check 'cs16: the duck pop has two switchable modes and P-D skips one friction tick' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_mode", "0"' -and `
     $cs16MainText -match 'MANAGED: the cs1\.6 menu page switches this' -and `
     $paramsText -match 'CS2U_ParamAdd\("cs16movement_duck_pop_mode"[^\n]*PARAM_GROUP_CS16' -and `
     $cs16PhysText -match 'bool velMode = \(g_cvCS16DuckPopMode != null && GetConVarInt\(g_cvCS16DuckPopMode\) == 1\);' -and `
     $cs16PhysText -match 'float extraH = velMode \? hPop : \(directLift \? \(hPop - CS16_POP_NATIVE\) : \(hPop - nativeCredit\)\);' -and `
     $cs16PhysText -match 'bool popLanding = \(g_cvCS16DuckPopMode != null && GetConVarInt\(g_cvCS16DuckPopMode\) == 1\)' -and `
     $cs16PhysText -match 'if \(popLanding\)' -and `
     $cs16PhysText -match 'g_iCS16PopNoFricTicks\[client\]\+\+;' -and `
     $cs16PhysText -match 'CS16_Friction\(vel, dt, edge\);' -and `
     $cs16MainText -match 'mode=%d nofric=%d')


# ---- AUTO-POP (docs\66 §5.7): pressing on the landing tick ------------------
# A count-jump chain cannot spend a millisecond on the ground, and no client
# script can press that fast (crouch edge + round-trip is ground time; measured
# land 256.3 -> next take 250.7).  The server can, because it knows the landing
# tick.  The gate holds: off by default, requires the pop itself to be on,
# scoped to cs1.6 clients, raised BY the landing and answered by the next
# command (never by a timer), and logged as its own word.
Check 'cs16: auto-pop raises on the landing tick and is off by default' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_auto", "0"' -and `
     $cs16PhysText -match 'g_bCS16AutoPopRequest\[client\] = true;' -and `
     $cs16PhysText -match 'if \(g_bCS16AutoPopRequest\[client\]\)' -and `
     $cs16PhysText -match 'POP-AUTO client=%d tk=%d' -and `
     $cs16PhysText -match 'g_eCS16Model\[client\] == CS16_MODEL_CS16' -and `
     $sharedText -match 'bool\s+g_bCS16AutoPopRequest\[MAXPLAYERS \+ 1\];' -and `
     $cs16PhysText -match 'g_iCS16AutoPopFires\[client\]\+\+;')


# ---- 蹲键自动小跳 in modes 0/2 (owner report 2026-12-14) ---------------------
# A displacement pop is an UN-FULL duck release (full = held path >= duck_full_ms).
# A player holding duck at the landing has a full press, and the first attempt
# left the synthetic press without a release (the physical bit came back).  The
# fix pins three things: the assist implies the pop (duck_pop 0 + hold/auto 1
# must still raise POP-REQ), the lift owns a stand -> short press -> release
# cycle, and that release phase exists so TrackDuckIntent sees full=0.
Check 'cs16: the duck-key auto pop works in modes 0 and 2 (landing-tick jump)' `
    ($cs16PhysText -match 'stock bool CS16_DuckPopOn\(\)') -and `
    ($cs16PhysText -match 'bool basePopOn = CS16_DuckPopOn\(\);') -and `
    ($cs16PhysText -match 'if \(CS16_DuckPopOn\(\)\)') -and `
    ($cs16PhysText -match 'g_bCS16PopDirect\[client\] = \(popModeNow != 1\);') -and `
    ($cs16PhysText -match 'CS16_PopConstArm\(client\);') -and `
    ($cs16PhysText -match 'directLift \? \(hPop - CS16_POP_NATIVE\) : \(hPop - nativeCredit\)') -and `
    ($cs16PhysText -match 'POP-AUTO client=%d tk=%d src=%d mode=%d direct=%d') -and `
    ($cs16MainText -match 'void CS16_PopConstArm\(int client = 0\)') -and `
    ($cs16MainText -match 'else if \(directLift\)') -and `
    ($sharedText -match 'bool\s+g_bCS16PopDirect\[MAXPLAYERS \+ 1\];')


# ---- the assist pair (docs\71): landing-tick jump, in two scopes ----
# Both features are the same machinery: raise the request on the LANDING tick, answer
# it on the next command, and skip that command's friction (the ground tick exists
# only to hand over the jump).  The BHOP half needs TWO commands, not one: measured
# 2026-12-12 19:4x, an OR'ed IN_JUMP is ignored while the player is already holding
# the key (no press edge), so the first command clears the bit and the second one sets
# it.  The gate pins that pair (edge 2 -> clear, edge 1 -> set) because losing it turns
# the row back into "logs a delivery, never leaves the ground" (docs\71 §5.3).  The personal scope adds one condition -- that client's
# own key must still be down -- which is exactly what the page's 个人 header claims.
# Pinned: both cvars default 0, the own-key read on both sides, the two log words, the
# base switch (duck_pop) still required for the pop half, and the friction skip.
# docs\72: cs16's detours are installed from OnPluginStart and the post-hook return
# address cannot be resolved on a CLIENT build -- "[DHOOKS] FATAL: Failed to find return
# address" and the game dies on the first SPACE (client dump: 0xC0000005, execute at 0,
# measured 2026-12-12 21:14:36 / 21:36:02).  The guard is IsDedicatedServer(), and both
# setups must sit INSIDE the else branch: a guard that still calls them is no guard.
# docs\72: the split is by HOOK KIND, not by host.  Pre hooks (SetupMove / FullWalkMove /
# Friction / CheckParameters) need no return address and are installed everywhere -- that is
# the parity half.  The jump-impulse POST hook is the one thing a client build cannot carry:
# measured twice (21:46:36 "post detour installed (return type primary)" then 21:47:55
# "[DHOOKS] FATAL: Failed to find return address"), i.e. both shapes are accepted and both
# die at the first call.  The switch stays as a diagnostic and defaults to 0 there.
$listenDetoursDefault = ($cs16MainText -match 'CreateConVar\("cs16movement_listen_detours", "0"')
$preHooksUnconditional = ($cs16MainText -match '(?s)CS16_VelHookSetup\(\);.*?if \(allowJumpPost\)')
$jumpPostGated = ($cs16MainText -match 'bool allowJumpPost = dedicated') -and ($cs16MainText -match 'CS16_JumpHookSetup\(\);')
$ladder = ($cs16PhysText -match 'ReturnType tries\[2\];') -and `
          ($cs16PhysText -match 'tries\[0\] = ReturnType_Bool;') -and `
          ($cs16PhysText -match 'tries\[0\] = ReturnType_Void;') -and `
          ($cs16PhysText -match 'for \(int t = 0; t < 2; t\+\+\)') -and `
          ($cs16PhysText -match 'no return-type variant was accepted')
# docs\73 §七: ONE artifact, no build-time split by host.  The three smx are byte-identical on a
# dedicated server and on a client-hosted one; host differences may only be RUNTIME capability
# probes.  This gate rejects the two shapes that would quietly fork the product: a host-specific
# compile flag, and IsDedicatedServer() used anywhere other than the probe entry point.
$hostFiles = @(Get-ChildItem -LiteralPath $SrcDir -Filter *.sp -File | ForEach-Object { $_.FullName }) +
             @(Get-ChildItem -LiteralPath $SrcDir -Filter *.inc -File | ForEach-Object { $_.FullName })
$hostCondCompile = @($hostFiles | Where-Object {
    $t = Get-Content -Raw -Encoding UTF8 $_
    $t -match '(?m)^\s*#if.*(dedicated|listen)' -or $t -match '#define\s+CS2U_(DEDICATED|LISTEN)'
}).Count
$hostChecks = @($hostFiles | ForEach-Object {
    $t = Get-Content -Raw -Encoding UTF8 $_
    ([regex]::Matches($t, 'IsDedicatedServer\(\)')).Count
}) | Measure-Object -Sum
Check 'build: one artifact -- no host-conditional compilation' ($hostCondCompile -eq 0)
Check 'build: host detection lives in probe entry points only' ($hostChecks.Sum -le 4)

Check 'cs16: the jump post-hook is the only thing a listen host skips' `
    ($listenDetoursDefault -and $preHooksUnconditional -and $jumpPostGated -and $ladder)

Check 'cs16: the assist pair stops on key release, in both scopes' `
    ($cs16MainText -match 'CreateConVar\("cs16movement_duck_pop_hold", "0"' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_bhop_hold", "0"' -and `
     $cs16MainText -match 'CreateConVar\("cs16movement_bhop_auto", "0"' -and `
     $cs16MainText -match 'HOLD-JUMP AUTO BHOP' -and `
     $sharedText -match 'ConVar\s+g_cvCS16DuckPopHold = null;' -and `
     $sharedText -match 'ConVar\s+g_cvCS16BhopHold = null;' -and `
     $sharedText -match 'ConVar\s+g_cvCS16BhopAuto = null;' -and `
     $sharedText -match 'int\s+g_iCS16AutoPopSrc\[MAXPLAYERS \+ 1\];' -and `
     $sharedText -match 'int\s+g_iCS16BhopSrc\[MAXPLAYERS \+ 1\];' -and `
     $cs16PhysText -match '\(g_iCS16Buttons\[client\] & IN_DUCK\) != 0' -and `
     $cs16PhysText -match '\(g_iCS16Buttons\[client\] & IN_JUMP\) != 0' -and `
     $cs16PhysText -match 'g_iCS16AutoPopSrc\[client\] = popAutoSw \? 1 : 2;' -and `
     $cs16PhysText -match 'g_iCS16BhopSrc\[client\] = bhopAutoSw \? 1 : 2;' -and `
     $cs16PhysText -match 'bool autoAll  = \(popAutoSw \|\| popHoldSw\) && \(g_iCS16Buttons\[client\] & IN_DUCK\) != 0;' -and `
     $cs16PhysText -match '\(buttons & IN_DUCK\) != 0' -and `
     $cs16PhysText -match '\|\| \(!stillHeld && g_iCS16BhopEdge\[client\] == 1\)' -and `
     $cs16PhysText -match 'bool stillHeld = \(g_iCS16Buttons\[client\] & IN_JUMP\) != 0;' -and `
     $cs16PhysText -match 'bool bhopAll  = \(bhopAutoSw \|\| bhopHoldSw\) && \(g_iCS16Buttons\[client\] & IN_JUMP\) != 0;' -and `
     $cs16PhysText -match 'g_iCS16BhopEdge\[client\] = 2;' -and `
     $cs16PhysText -match 'buttons &= ~IN_JUMP;' -and `
     $cs16PhysText -match 'g_iCS16BhopEdge\[client\] = 1;' -and `
     $cs16PhysText -match 'POP-HOLD-ARM client=%d tk=%d' -and `
     $cs16PhysText -match 'BHOP-HOLD client=%d tk=%d src=%d' -and `
     $cs16PhysText -match 'BHOP-CANCEL client=%d tk=%d' -and `
     $cs16PhysText -match 'g_bCS16BufferJump\[client\] = true;')


# ---- JUMP GRACE (docs\66 §5.9): widen the engine's jump window --------------
# Owner's correction: "stuck feet" is not only "the pop cannot lift", it is also
# "I pressed jump and it was swallowed".  The engine wants FL_ONGROUND on the
# very command that carries IN_JUMP, so a jump one tick late simply does not
# happen.  Grace asserts FL_ONGROUND for that one command -- the engine still
# runs its own jump path -- and skips friction on it, because that manufactured
# ground tick must not be charged to the player.
Check 'cs16: jump buffer remembers an in-air press and delivers it on landing' `
    (($cs16MainText -match 'CreateConVar\("cs16movement_jump_buffer", "8"') -and `
     ($cs16MainText -match 'JUMP BUFFER') -and `
     ($paramsText -match 'CS2U_ParamAdd\("cs16movement_jump_buffer"[^\n]*PARAM_GROUP_CS16') -and `
     ($paramsText -match '连跳衔接宽限') -and `
     ($cs16PhysText -match 'g_iCS16JumpBufTick\[client\] = GetGameTickCount\(\);') -and `
     ($cs16PhysText -match '\(g_iCS16PrevButtons\[client\] & IN_JUMP\) == 0') -and `
     ($cs16PhysText -match 'buttons \|= IN_JUMP;') -and `
     ($cs16PhysText -match 'JUMP-BUFFER client=%d dt=%d buf=%d') -and `
     ($cs16PhysText -match 'if \(g_bCS16BufferJump\[client\]\)\s*\r?\n\s*popLanding = true;') -and `
     ($cs16MainText -match 'buffer=%d fires=%d'))


# ---- MENU CYCLE CANDIDATES (docs\66 §5.10) ---------------------------------
# CS2U_ParamCand() had zero callers, so every integer switch rendered a
# "（切换 / cycle）" row whose click fell into an empty candidate list and
# returned silently.  The owner hit it on both new cs1.6 rows.  Gate: the adder
# populates small integer ranges itself, the wide jump buffer registers a sparse
# 0/8/16 ladder at its call site, and an empty list now says so instead of doing
# nothing.
Check 'menu: integer switches have cycle candidates and never fail silently' `
    (($paramsText -match 'CS2U_ParamCand\(i, cand\);') -and `
     ($paramsText -match 'type == PARAM_TYPE_INT && \(maxValue - minValue\) <= 4\.0') -and `
     ($paramsText -match 'CS2U_ParamCand\(p, "16"\);') -and `
     ($paramsText -match 'CS2U_ParamCand\(p, "32"\);') -and `
     ($menuText   -match '没有可选档位') -and `
     ($menuText   -match 'no candidates for this row'))

# ---- summary ---------------------------------------------------------------
Write-Host ''
# P1 (docs\26): publish the machine-derived check count for doclint's claims
# gate.  build\ is gitignored so this never pollutes the tree, and it is
# rewritten on every run, so it can never go stale.
[System.IO.File]::WriteAllText((Join-Path $ProjectRoot 'build\verify.count'), [string]$checks, (New-Object System.Text.UTF8Encoding($false)))
if ($failures.Count -eq 0) {
    Write-Host ("VERIFY PASS ({0} checks)" -f $checks) -ForegroundColor Green
    exit 0
}
Write-Host ("VERIFY FAIL ({0}/{1} checks failed): {2}" -f $failures.Count, $checks, ($failures -join '; ')) -ForegroundColor Red
exit 1