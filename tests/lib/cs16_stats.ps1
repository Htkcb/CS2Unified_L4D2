# tests/lib/cs16_stats.ps1 -- parse `sm_cs16_stats` and judge on the right channel.
#
# WHY THIS IS A LIBRARY
#   The driver (tests\_cs16_client.ps1) and the K4/K3 script (tests\_cs16_kz.ps1)
#   both read the plugin telemetry, and since 2026-12-09 that telemetry carries
#   TWO speed channels (docs\31 C-1):
#
#     peak  = the value the module wrote back into m_vecVelocity and read again.
#             It describes the MODEL, not the player: the engine integrated the
#             position with its own friction/acceleration inside the same tick.
#     ppeak = |origin - lastOrigin| / dt, the run peak of the displacement rate.
#             This is the only figure a cross-engine comparison may use.
#
#   Keeping the parse and the choice in one place means the rule cannot drift
#   between callers, and it can be exercised without a game (see
#   tests\cs16_channels_selftest.ps1).
#
# ASCII only on purpose (tools\verify.ps1 checks BOMs on non-ASCII scripts).

# A divergence above this is a WARN, never a verdict: it says the model and the
# engine disagree about how fast the player moved, which is a fact about the
# model (docs\31 C-1), not about whether this particular run was usable.
$script:Cs16DivergenceWarnPct = 5.0

# One parsed line of sm_cs16_stats.  Absent fields stay negative so "field
# missing" can never be read as zero.
#
# $Tag is the word between "[CS16] " and "client=": 'who', 'anchor', 'kz' --
# or '' for the main row, which has no tag.
function Get-Cs16StatsRow {
    param(
        [string]$Tag,
        [string]$Text,
        [int]$Client = -1
    )
    $pat = '\[CS16\] ' + $(if ($Tag) { $Tag + ' ' } else { '' }) + 'client=' + $Client + '\b'
    $line = ''
    foreach ($l in ($Text -split "`r?`n")) {
        if ($l -match $pat) { $line = $l.Trim(); break }
    }
    $row = [pscustomobject]@{
        raw = $line; model = -1; state = -1; speed = -1.0; target = -1.0; peak = -1.0
        # ppeak: the position channel (docs\31 C-1).
        ppeak = -1.0
        land = 0.0; landN = -1; jumps = -1; active = -1
        # kz line: distance, air ticks, takeoff/landing speed, the vertical
        # impulse the engine ended up with, and the landing drop.
        len = -1; air = -1; take = -1.0; vz = -1.0; dz = 0.0
        # kz line, K1 air channel (docs\34 §7): the speed peak restricted to the
        # airborne ticks and the gain over the takeoff speed.  airx <= 0 means
        # the air term was never exercised, so peak/ppeak are GROUND numbers.
        airpk = -1.0; airx = -1.0
        # servo line: whether the tick-accurate position channel is on.  With
        # hook=0 ppeak falls back to OnGameFrame's "3D displacement / measured
        # frame delta", which inflates on short frames (measured 2026-12-10:
        # 960 and 1680 u/s against a true 250).  See docs\35 §10.
        hook = -1; gain = -1.0; q = -1.0; dsp = -1.0
        # Key-path wish vector (written by the engine input, not by forcewish).
        wx = [double]::NaN; wy = [double]::NaN
        ax = [double]::NaN; ay = [double]::NaN; az = [double]::NaN
    }
    if (-not $line) { return $row }
    if ($line -match 'model=(\d+)') { $row.model = [int]$Matches[1] }
    if ($line -match 'state=(\d+)') { $row.state = [int]$Matches[1] }
    if ($line -match ' speed=([\d.]+)') { $row.speed = [double]$Matches[1] }
    if ($line -match ' target=([\d.]+)') { $row.target = [double]$Matches[1] }
    if ($line -match ' peak=([\d.]+)') { $row.peak = [double]$Matches[1] }
    # " ppeak=" can never be matched by " peak=" above: the space anchor rules
    # it out, which is why the order of these two lines does not matter.
    if ($line -match ' ppeak=([\d.]+)') { $row.ppeak = [double]$Matches[1] }
    if ($line -match ' land=(-?[\d.]+)') { $row.land = [double]$Matches[1] }
    if ($line -match ' landN=(\d+)') { $row.landN = [int]$Matches[1] }
    if ($line -match ' jumps=(\d+)') { $row.jumps = [int]$Matches[1] }
    if ($line -match ' active=(\d+)') { $row.active = [int]$Matches[1] }
    if ($line -match ' len=(-?\d+)') { $row.len = [int]$Matches[1] }
    if ($line -match ' air=(-?\d+)') { $row.air = [int]$Matches[1] }
    if ($line -match ' take=([\d.]+)') { $row.take = [double]$Matches[1] }
    if ($line -match ' vz=(-?[\d.]+)') { $row.vz = [double]$Matches[1] }
    if ($line -match ' dz=(-?[\d.]+)') { $row.dz = [double]$Matches[1] }
    if ($line -match ' airpk=(-?[\d.]+)') { $row.airpk = [double]$Matches[1] }
    if ($line -match ' airx=(-?[\d.]+)') { $row.airx = [double]$Matches[1] }
    if ($line -match ' hook=(\d+)') { $row.hook = [int]$Matches[1] }
    if ($line -match ' gain=([\d.]+)') { $row.gain = [double]$Matches[1] }
    if ($line -match ' q=([\d.]+)') { $row.q = [double]$Matches[1] }
    if ($line -match ' dsp=([\d.]+)') { $row.dsp = [double]$Matches[1] }
    if ($line -match ' wish=(-?[\d.]+),(-?[\d.]+)') { $row.wx = [double]$Matches[1]; $row.wy = [double]$Matches[2] }
    if ($line -match ' pos=(-?[\d.]+),(-?[\d.]+),(-?[\d.]+)') {
        $row.ax = [double]$Matches[1]; $row.ay = [double]$Matches[2]; $row.az = [double]$Matches[3]
    }
    return $row
}

# Which number a verdict may use, and how far the two channels disagree.
#   value = the number to judge (position channel when present)
#   pos   = ppeak (-1 when the plugin predates the channel)
#   vel   = peak
#   div   = |vel - pos| / max(vel, pos) * 100, or $null when it cannot be formed
#   warn  = div > threshold
#   note  = set when the caller must say something about the choice out loud
function Resolve-SpeedChannel {
    param($Row, [string]$Case)
    $vel = [double]$Row.peak
    $pos = [double]$Row.ppeak
    if ($pos -lt 0) {
        # Plugin older than 2026-12-09: no position channel.  Use the old number,
        # but say so -- silently keeping it is how a self-judging model passed.
        return [pscustomobject]@{
            value = $vel; pos = $pos; vel = $vel; div = $null; warn = $false
            note = ("{0}: ppeak absent (plugin older than 2026-12-09); judged on peak={1}" -f $Case, $vel)
        }
    }
    $div = $null
    if ($vel -gt 0 -and $pos -gt 0) {
        $div = [math]::Round(100.0 * [math]::Abs($vel - $pos) / [math]::Max($vel, $pos), 1)
    }
    $warn = ($null -ne $div -and $div -gt $script:Cs16DivergenceWarnPct)
    $note = if ($null -eq $div) { ("{0}: velocity channel empty; judged on ppeak={1}" -f $Case, $pos) } else { '' }
    return [pscustomobject]@{ value = $pos; pos = $pos; vel = $vel; div = $div; warn = $warn; note = $note }
}

# K1 (docs\34 §7): the only channel that can carry an air-acceleration verdict.
#   ratio  = airpk / target
#   valid  = the sample actually exercised the air term (airborne ticks existed
#            AND the speed rose while airborne)
#   why    = the receipt that failed, or ''
# Anything else -- no jump, no airborne gain -- is a void sample, exactly like a
# wall hit: judging it would be judging a ground number under an air label.
function Resolve-AirChannel {
    param($Row, [string]$Case, [double]$Target = -1, [double]$MinTakeRatio = 0.0)
    $pk = [double]$Row.airpk
    $x = [double]$Row.airx
    $air = [int]$Row.air
    # airpk/airx live on the `kz` row; target lives on the main row, so the
    # caller may hand it in instead of requiring one merged object.
    $tgt = if ($Target -ge 0) { $Target } else { [double]$Row.target }
    # Denominator = the MEASURED takeoff speed, which is what the CS 1.6
    # reference divides by (air_pk / take_hsp).  Dividing by the target assumed
    # every run-up reached it: since the one-application-per-tick fix (docs\37
    # 6.2) the honest ground ramp needs ~0.5 s, and a window that jumps before
    # that starts the flight at ~230 u/s -- peak/250 then reports a 0.08 deficit
    # that belongs to the runway, not to the air term.
    $take = [double]$Row.take
    if ($pk -lt 0 -or $x -lt 0) {
        return [pscustomobject]@{
            ratio = -1.0; pk = $pk; gain = $x; air = $air; take = $take; den = -1.0; valid = $false
            why = ("{0}: airpk/airx absent (plugin older than 2026-12-10); an air verdict is not available" -f $Case)
        }
    }
    if ($air -le 0) {
        return [pscustomobject]@{
            ratio = -1.0; pk = $pk; gain = $x; air = $air; take = $take; den = -1.0; valid = $false
            why = ("{0}: no airborne ticks in the window (air=0); the sample is a GROUND number" -f $Case)
        }
    }
    if ($x -le 0.0) {
        return [pscustomobject]@{
            ratio = -1.0; pk = $pk; gain = $x; air = $air; take = $take; den = -1.0; valid = $false
            why = ("{0}: airborne speed never rose (airx={1}); the air term was not exercised (docs\34 §2)" -f $Case, $x)
        }
    }
    $den = if ($take -gt 0.0) { $take } else { $tgt }
    if ($den -le 0) {
        return [pscustomobject]@{ ratio = -1.0; pk = $pk; gain = $x; air = $air; take = $take; den = -1.0; valid = $false; why = ("{0}: target speed unknown" -f $Case) }
    }
    # A short runway is not a small error: the air budget is speed dependent, so
    # a flight that starts at 230 gains more than one that starts at 250 and the
    # two runs are not comparable at all.  Void it and say why.
    if ($take -gt 0.0 -and $tgt -gt 0.0 -and $MinTakeRatio -gt 0.0 -and ($take / $tgt) -lt $MinTakeRatio) {
        return [pscustomobject]@{
            ratio = -1.0; pk = $pk; gain = $x; air = $air; take = $take; den = $den; valid = $false
            why = ("{0}: run-up stopped at take={1} of target={2} (floor {3}); the air budget depends on the speed the flight starts with, so the window is not comparable" -f $Case, [math]::Round($take, 2), [math]::Round($tgt, 2), $MinTakeRatio)
        }
    }
    return [pscustomobject]@{ ratio = [math]::Round($pk / $den, 3); pk = $pk; gain = $x; air = $air; take = $take; den = $den; valid = $true; why = '' }
}
