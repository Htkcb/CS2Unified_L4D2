# tests\_client_type.ps1 -- type text into the RUNNING game window.
#
# WHY
#   2026-12-08: WScript.Shell SendKeys reaches a normal Win32 text control (which
#   is why typing into the -console window worked) but NOT the game itself: the
#   client reads raw input, so WM_CHAR-based text never arrives.  Everything that
#   has to be typed inside the game -- `connect ip:port` in the in-game console
#   (con_enable 1 is already set in config.cfg), a menu command -- needs scan
#   codes, exactly like the movement keys in tests\_cs16_client.ps1.
#
#   This types a string with keybd_event, character by character, using
#   MapVirtualKey for the scan code and a shift for the symbols that need it.
#   Only the printable ASCII a console command needs: a-z, 0-9, space, and
#   . : / _ - = ( ) " ' , ; [ ] * and the shifted forms.
#
# USAGE
#   <ps> -File tests\_client_type.ps1 -Text 'connect <DS_HOST>:27016' -OpenConsole
#   <ps> -File tests\_client_type.ps1 -Text 'hideconsole'
#
#   -OpenConsole sends the toggle key first (backquote), -Enter presses Enter at
#   the end.  Both default to on when -Text looks like a console command.
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

param(
    [Parameter(Mandatory)][string]$Text,
    # Send the console toggle key before typing.
    [switch]$OpenConsole,
    # Press Enter after typing (default: yes).
    [bool]$PressEnter = $true,
    # Delay between characters: the console needs a moment per keystroke.
    [int]$CharDelayMs = 25
)

$ErrorActionPreference = 'Stop'

Add-Type -Name ClientType -Namespace W -MemberDefinition @'
[DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, System.UIntPtr e);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
[DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern uint MapVirtualKey(uint uCode, uint uMapType);
'@

# 0xC0 = VK_OEM_3 (backquote / tilde), the console toggle.  This said 0x30 until
# 2026-12-10, which is VK_0: the helper typed a literal "0" and never opened the
# console.  It went unnoticed because every earlier join used the external
# -console window instead of the in-game overlay.
$VK_OEM_3 = 0xC0
$VK_SHIFT = 0x10
$VK_RETURN = 0x0D
$VK_SPACE = 0x20
$KEYUP = 0x2

$proc = Get-Process left4dead2 -ErrorAction SilentlyContinue
if (-not $proc) { 'CLIENT ABSENT'; exit 1 }
$hwnd = $proc.MainWindowHandle
if ($hwnd -eq 0) { 'NO WINDOW'; exit 1 }

# Bring the game to the front: scan codes go to the focused window, and a stray
# Steam or console window would swallow the whole line.
$null = [W.ClientType]::SetForegroundWindow($hwnd)
Start-Sleep -Milliseconds 400

function Send-Key([byte]$vk, [bool]$shift) {
    $sc = [byte]([W.ClientType]::MapVirtualKey($vk, 0))
    if ($shift) { [W.ClientType]::keybd_event($VK_SHIFT, 0, 0, [UIntPtr]::Zero) }
    [W.ClientType]::keybd_event($vk, $sc, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 15
    [W.ClientType]::keybd_event($vk, $sc, $KEYUP, [UIntPtr]::Zero)
    if ($shift) { [W.ClientType]::keybd_event($VK_SHIFT, 0, $KEYUP, [UIntPtr]::Zero) }
    Start-Sleep -Milliseconds $CharDelayMs
}

if ($OpenConsole -or $Text -match '^(connect|hideconsole|disconnect)') {
    Send-Key $VK_OEM_3 $false
    Start-Sleep -Milliseconds 500
}

$shifted = @{
    ':' = 0xBA; '"' = 0xDE; "'" = 0xDE; '_' = 0xBD; '+' = 0xBB
    '(' = 0x39; ')' = 0x30; '*' = 0x38; '?' = 0xBF; '!' = 0x31
}
$plain = @{
    '.' = 0xBE; ',' = 0xBC; '/' = 0xBF; '-' = 0xBD; '=' = 0xBB
    ';' = 0xBA; '[' = 0xDB; ']' = 0xDD; ' ' = 0x20; '\' = 0xDC
}

foreach ($c in $Text.ToCharArray()) {
    # Hashtable keys are strings while a char is not, so compare as strings --
    # without this every punctuation character is reported as unsupported.
    $ch = [string]$c
    if ($ch -match '^[a-z]$') {
        Send-Key ([byte][char]$ch.ToUpper()) $false
    }
    elseif ($ch -match '^[A-Z]$') {
        Send-Key ([byte][char]$ch) $true
    }
    elseif ($ch -match '^[0-9]$') {
        Send-Key ([byte][char]$ch) $false
    }
    elseif ($shifted.ContainsKey($ch)) {
        Send-Key ([byte]$shifted[$ch]) $true
    }
    elseif ($plain.ContainsKey($ch)) {
        Send-Key ([byte]$plain[$ch]) $false
    }
    else {
        Write-Host ("SKIP unsupported character: '{0}'" -f $ch) -ForegroundColor Yellow
    }
}

if ($PressEnter) {
    Send-Key $VK_RETURN $false
}

Write-Host ("TYPED {0} char(s) into pid={1}" -f $Text.Length, $proc.Id) -ForegroundColor Green
exit 0
