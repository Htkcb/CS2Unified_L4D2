# Minimal Source RCON client used by the CS2Unified smoke tests.
# Protocol note: the DS-side RCON helper used to send EXECCOMMAND as type 3 (AUTH), so the
# server answers id=-1 and never runs the command. This client uses the correct
# values: AUTH=3, EXECCOMMAND=2, AUTH_RESPONSE=2, RESPONSE_VALUE=0.
param(
    [string]$Server = '127.0.0.1',
    [int]$Port = 27016,
    [string]$Password,
    [string[]]$Command = @('sm version'),
    [int]$ReadTimeoutMs = 1500
)

$ErrorActionPreference = 'Stop'
if (-not $Password) { $Password = $env:CS2U_RCON_PASSWORD }
if (-not $Password) { throw 'Pass -Password or set CS2U_RCON_PASSWORD.' }

function Send-Packet([int]$id, [int]$type, [string]$body) {
    $b = [Text.Encoding]::UTF8.GetBytes($body)
    $payload = New-Object 'System.Collections.Generic.List[byte]'
    $payload.AddRange([BitConverter]::GetBytes([int]$id))
    $payload.AddRange([BitConverter]::GetBytes([int]$type))
    $payload.AddRange($b)
    $payload.Add(0); $payload.Add(0)
    $size = [BitConverter]::GetBytes([int]$payload.Count)
    $out = New-Object byte[] (4 + $payload.Count)
    [Array]::Copy($size, 0, $out, 0, 4)
    $payload.CopyTo($out, 4)
    $script:stream.Write($out, 0, $out.Length)
    $script:stream.Flush()
}

function Read-Packet {
    $hdr = New-Object byte[] 4
    $n = 0
    try { $n = $script:stream.Read($hdr, 0, 4) } catch { return $null }
    if ($n -lt 4) { return $null }
    $size = [BitConverter]::ToInt32($hdr, 0)
    if ($size -lt 10 -or $size -gt 4MB) { return $null }
    $buf = New-Object byte[] $size
    $read = 0
    while ($read -lt $size) {
        $r = $script:stream.Read($buf, $read, $size - $read)
        if ($r -le 0) { break }
        $read += $r
    }
    $bodyLen = $size - 10
    $body = ''
    if ($bodyLen -gt 0) { $body = [Text.Encoding]::UTF8.GetString($buf, 8, $bodyLen) }
    [pscustomobject]@{
        id   = [BitConverter]::ToInt32($buf, 0)
        type = [BitConverter]::ToInt32($buf, 4)
        body = $body
    }
}

$client = New-Object System.Net.Sockets.TcpClient
$client.Connect($Server, $Port)
$stream = $client.GetStream()
$stream.ReadTimeout = $ReadTimeoutMs

Send-Packet 1 3 $Password
$auth = $null
for ($i = 0; $i -lt 8; $i++) {
    $p = Read-Packet
    if ($null -eq $p) { break }
    # L4D2 replies to AUTH with id=1; the response type is 2 (AUTH_RESPONSE)
    # on some builds but 0 (RESPONSE_VALUE) on this one (measured 2026-11-07,
    # SourceMod 1.12 / L4D2 DS). Key on the id, not the type: a wrong password
    # comes back as id -1, which is what the check below rejects.
    if ($p.id -eq 1) { $auth = $p; break }
}
if ($null -eq $auth -or $auth.id -ne 1) {
    Write-Output 'RCON AUTH FAILED'
    $client.Close()
    exit 1
}

$rid = 10
foreach ($cmd in $Command) {
    Send-Packet $rid 2 $cmd
    $sb = New-Object System.Text.StringBuilder
    # Read until SILENCE, keyed by the command's id.  The old fixed 1200 ms
    # window from SEND time lost replies on a loaded machine: a reply arriving
    # after its window was left in the stream, silently discarded by the NEXT
    # command's id check, and that command then reported an empty response
    # (measured 2026-12-07: weapons suite, first reply of a two-command batch).
    # Now each Read-Packet blocks up to ReadTimeoutMs; a timeout means the
    # reply stream is complete.
    while ($true) {
        $p = Read-Packet
        if ($null -eq $p) { break }                      # silence: done
        if ($env:CS2U_RCON_DEBUG) { Write-Host ("  [pkt] id={0} type={1} blen={2}" -f $p.id, $p.type, $p.body.Length) }
        if ($p.id -ne $rid) { continue }                 # stale packet from an earlier command
        if ($p.type -eq 0) { [void]$sb.Append($p.body) }
        if ($p.body.Length -eq 0) { break }              # end-of-response terminator
    }
    Write-Output ("### " + $cmd)
    Write-Output ($sb.ToString().Trim([char]0).TrimEnd())
    $rid++
}

$client.Close()
