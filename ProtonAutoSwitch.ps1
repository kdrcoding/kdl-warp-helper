# Proton Auto Switch - gives your MEGA download a new IP by itself.
#
# How it works:
# - You put a few Proton VPN WireGuard config files (*.conf, free servers) in the
#   "proton-configs" folder next to this script.
# - It connects one of them with WireGuard for Windows (a tray icon shows up).
# - It watches MEGA Easy Downloader. When MEGA says the download limit is reached,
#   it switches to the next config = new IP, and the download continues by itself.
# - When no download has run for 3 minutes, it disconnects and quits.
#
# Needs: WireGuard for Windows, run as administrator (the .bat asks once).
# The Proton VPN app itself must be DISCONNECTED while this runs.
param([switch]$Once)   # -Once: connect the first config, show the IP, quit (test)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

$wg       = 'C:\Program Files\WireGuard\wireguard.exe'
$confDir  = Join-Path $PSScriptRoot 'proton-configs'
$dataDir  = Join-Path $env:LOCALAPPDATA 'MegaEasyDownloader'
$work     = Join-Path $dataDir 'megaswitch.conf'     # tunnel name = megaswitch
$tunnel   = 'megaswitch'
$stateFile= Join-Path $dataDir 'proton-switch.json'
$log      = Join-Path $dataDir 'proton-switch.log'
$kdlLog   = Join-Path $dataDir 'engine.log'           # written by MEGA Easy Downloader
$engStat  = Join-Path $dataDir 'engine-status.txt'    # state|unix time|done|total
$restHours = 6      # a server MEGA blocked is skipped for this long
$graceSec  = 45     # after a switch, ignore older limit messages this long
$idleQuit  = 180    # no download running this long = done, disconnect and quit
$slowMBps  = 1      # slower than this (MB per second) for a whole minute = switch to a faster server
$slowSec   = 60
$slowRestMin = 30   # a slow server is skipped for this long (a blocked one for $restHours hours)
$appSettings = Join-Path $dataDir 'settings.json'  # MEGA Easy Downloader's settings: autoSwitch on/off, slowMBps
function Get-AppSettings { try { Get-Content -LiteralPath $appSettings -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null } }

New-Item -ItemType Directory -Force $dataDir | Out-Null
function Write-Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m" | Add-Content $log }

function Show-Error($text) {
    [System.Windows.Forms.MessageBox]::Show($text, 'Proton Auto Switch', 'OK', 'Warning') | Out-Null
}

# ---------- checks ----------
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Show-Error "Please start it with 'Start Proton Auto Switch.bat' (it needs administrator rights to switch VPN servers)."
    return
}
if (-not (Test-Path $wg)) {
    Show-Error "WireGuard for Windows is not installed.`n`nGet it free from https://www.wireguard.com/install/ and start this again."
    return
}
$confs = @(Get-ChildItem -LiteralPath $confDir -Filter *.conf -ErrorAction SilentlyContinue | Sort-Object Name)
if ($confs.Count -lt 2) {
    New-Item -ItemType Directory -Force $confDir | Out-Null
    Show-Error "Put at least 2 Proton VPN WireGuard files (*.conf) in this folder:`n`n$confDir`n`nThe README shows how to get them (free)."
    Start-Process explorer.exe $confDir
    return
}
if (Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -match 'Proton' }) {
    Show-Error "Proton VPN app is still connected.`n`nOpen Proton VPN, click Disconnect, then start this again."
    return
}
$mutex = New-Object System.Threading.Mutex($false, 'Global\MegaProtonAutoSwitch')
$got = $false
try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
if (-not $got) {
    # An older copy is running: close it and take over (so updates apply without tray clicks).
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match 'ProtonAutoSwitch\.ps1' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    try { $got = $mutex.WaitOne(10000) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    if (-not $got) { Show-Error 'Proton Auto Switch is already running (see the tray, bottom right).'; return }
}

# ---------- state: when MEGA blocked each config ----------
$script:blocked = @{}
if (Test-Path $stateFile) {
    try {
        (Get-Content $stateFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object {
            $v = $_.Value
            if ($v -isnot [string] -and $v.value) { $v = $v.value }   # old files saved the whole date object
            try { $script:blocked[$_.Name] = [datetime]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() } catch {}
        }
    } catch {}
}
# Dates saved as plain round-trip text (o) so they read back the same on any PC.
function Save-State {
    $o = [ordered]@{}; foreach ($k in $script:blocked.Keys) { $o[$k] = $script:blocked[$k].ToUniversalTime().ToString('o') }
    $o | ConvertTo-Json | Set-Content $stateFile
}

function Get-Ip {
    try {
        $t = (Invoke-WebRequest https://1.1.1.1/cdn-cgi/trace -UseBasicParsing -TimeoutSec 8).Content
        (($t -split "`n") | Where-Object { $_ -match '^ip=' }) -replace '^ip=', ''
    } catch { $null }
}

function Disconnect-Tunnel {
    & $wg /uninstalltunnelservice $tunnel 2>$null | Out-Null
    for ($i = 0; $i -lt 20 -and (Get-Service "WireGuardTunnel`$$tunnel" -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
}

# Next config that MEGA did not block in the last $restHours hours (oldest block first if all are).
function Get-NextConf {
    $now = Get-Date
    # Read the folder again so newly added server files are used without a restart.
    $fresh = @(Get-ChildItem -LiteralPath $confDir -Filter *.conf -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($fresh.Count -ge 2) {
        if ($fresh.Count -ne $script:confs.Count) { Write-Log "server files now: $($fresh.Count)" }
        $script:confs = $fresh
    }
    $confs = $script:confs
    $n = $confs.Count
    for ($k = 1; $k -le $n; $k++) {
        $c = $confs[($script:idx + $k) % $n]
        $b = $script:blocked[$c.Name]
        if (-not $b -or ($now - $b).TotalHours -ge $restHours) { $script:idx = ($script:idx + $k) % $n; return $c }
    }
    $oldest = $confs | Sort-Object { $script:blocked[$_.Name] } | Select-Object -First 1
    $script:idx = [array]::IndexOf($confs, $oldest)
    return $oldest
}

# True when another server (not the current one) is rested and ready.
function Test-FreeServer {
    $now = Get-Date
    foreach ($c in @(Get-ChildItem -LiteralPath $confDir -Filter *.conf -ErrorAction SilentlyContinue)) {
        if ($c.Name -eq $script:current) { continue }
        $b = $script:blocked[$c.Name]
        if (-not $b -or ($now - $b).TotalHours -ge $restHours) { return $true }
    }
    return $false
}

function Connect-Next($why) {
    $icon.Text = 'Switching server...'
    $old = Get-Ip
    for ($try = 0; $try -lt $confs.Count; $try++) {
        $c = Get-NextConf
        Disconnect-Tunnel
        Copy-Item -LiteralPath $c.FullName $work -Force
        & $wg /installtunnelservice $work 2>$null | Out-Null
        $ip = $null
        for ($i = 0; $i -lt 10 -and -not $ip; $i++) { Start-Sleep 2; $ip = Get-Ip }
        if ($ip) {
            $script:current = $c.Name
            $script:switchedAt = Get-Date
            $script:switches++
            Write-Log "switch $script:switches ($why): $old -> $ip via $($c.Name)"
            $icon.Text = "Server: $($c.BaseName)  ($script:switches switches)"
            return $ip
        }
        Write-Log "  $($c.Name) gave no internet, trying the next one"
        $script:blocked[$c.Name] = Get-Date; Save-State
    }
    Disconnect-Tunnel
    Write-Log 'no config works; disconnected'
    $icon.ShowBalloonTip(10000, 'Proton Auto Switch', 'None of the config files connect. Get new ones from your Proton account.', 'Warning')
    return $null
}

# True when the downloader logged a MEGA limit message after the last switch (+ grace).
function Test-Limit {
    if (-not (Test-Path $kdlLog)) { return $false }
    $since = $script:switchedAt.AddSeconds($graceSec)
    if ((Get-Date) -lt $since) { return $false }
    foreach ($line in (Get-Content $kdlLog -Tail 300)) {
        if ($line -notmatch "transfer quota|509") { continue }
        try { $t = [datetime]::ParseExact($line.Substring(0, 23), 'yyyy-MM-dd HH:mm:ss.fff', $null) } catch { continue }
        if ($t -gt $since) { return $true }
    }
    $false
}

# A download is running when MEGA Easy Downloader updated its status in the last minute.
function Test-KdlRunning {
    try {
        $p = (Get-Content -LiteralPath $engStat -Raw -ErrorAction Stop).Split('|')
        $age = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [long]$p[1]
        return ($p[0] -in 'downloading', 'quota', 'listing', 'verifying') -and $age -lt 60
    } catch { return $false }
}

function Stop-All($text) {
    if ($timer) { $timer.Stop() }
    Disconnect-Tunnel
    Remove-Item $work -Force -ErrorAction SilentlyContinue
    Write-Log "STOP: $text"
    $icon.ShowBalloonTip(8000, 'Proton Auto Switch', "$text VPN off, normal internet back.", 'Info')
    Start-Sleep 8
    $icon.Visible = $false; $icon.Dispose()
    [System.Windows.Forms.Application]::Exit()
}

# ---------- tray ----------
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Shield
$icon.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$null = $menu.Items.Add('Switch server now', $null, { $script:blocked[$script:current] = Get-Date; Save-State; [void](Connect-Next 'by you') })
$null = $menu.Items.Add('Open config folder', $null, { Start-Process explorer.exe $confDir })
$null = $menu.Items.Add('Stop (VPN off)', $null, { Stop-All 'Stopped by you.' })
$icon.ContextMenuStrip = $menu

$script:idx = -1
$script:switches = 0
$script:current = ''
$script:switchedAt = Get-Date
$script:lastKdl = Get-Date
$script:busy = $false
$script:lastDone = -1
$script:slowNow = $slowMBps
$s0 = Get-AppSettings
$script:autoAtStart = [bool]($s0 -and $s0.autoSwitch)
$script:speed = New-Object System.Collections.Generic.List[object]
$script:lastDoneAt = Get-Date

Write-Log "started with $($confs.Count) configs"
$ip = Connect-Next 'start'
if ($Once) { "connected: $ip via $script:current"; Stop-All 'Test done.'; return }
if (-not $ip) { Stop-All 'Could not connect.'; return }
$icon.ShowBalloonTip(6000, 'Proton Auto Switch running', "New IP $ip. When MEGA's limit hits, it switches server by itself.", 'Info')

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 10000
$timer.Add_Tick({
    if ($script:busy) { return }
    $script:busy = $true
    try {
        # follow the switch and the speed limit set in MEGA Easy Downloader
        $as = Get-AppSettings
        if ($as -and $as.slowMBps) { $script:slowNow = [double]$as.slowMBps } else { $script:slowNow = $slowMBps }
        if ($script:autoAtStart -and $as -and $as.autoSwitch -eq $false) { Stop-All 'Turned off in MEGA Easy Downloader.'; return }
        if (Test-KdlRunning) { $script:lastKdl = Get-Date }
        elseif (((Get-Date) - $script:lastKdl).TotalSeconds -ge $idleQuit) { Stop-All 'No download running any more.'; return }
        # Only switch when MEGA said "limit" AND no bytes arrived for 45 s
        # (one refused connection while the others still download is not a real limit).
        try { $done = [long](Get-Content -LiteralPath $engStat -Raw -ErrorAction Stop).Split('|')[2] } catch { $done = -1 }
        if ($done -ne $script:lastDone) { $script:lastDone = $done; $script:lastDoneAt = Get-Date }
        $still = ((Get-Date) - $script:lastDoneAt).TotalSeconds -ge 45
        # Too slow for a whole minute (and not just paused by MEGA): try a faster server.
        $st = $null; try { $st = (Get-Content -LiteralPath $engStat -Raw -ErrorAction Stop).Split('|')[0] } catch {}
        $script:speed.Add(@{ t = Get-Date; b = $done })
        while ($script:speed.Count -gt 2 -and ((Get-Date) - $script:speed[0].t).TotalSeconds -gt ($slowSec + 15)) { $script:speed.RemoveAt(0) }
        $span = ($script:speed[$script:speed.Count - 1].t - $script:speed[0].t).TotalSeconds
        if ($st -eq 'downloading' -and $done -ge 0 -and $span -ge $slowSec -and ((Get-Date) - $script:switchedAt).TotalSeconds -ge 90) {
            $rate = ($done - $script:speed[0].b) / $span
            # Only when another rested server exists: reconnecting to the same one only makes it slower.
            if ($rate -lt $script:slowNow * 1MB -and (Test-FreeServer)) {
                # back-date the mark so this server rests only $slowRestMin minutes
                $script:blocked[$script:current] = (Get-Date).AddHours(-$restHours).AddMinutes($slowRestMin); Save-State
                [void](Connect-Next ("slow: {0:N2} MB/s" -f ($rate / 1MB)))
                $script:speed.Clear()
                return
            }
        }
        if ($still -and (Test-Limit)) {
            $script:blocked[$script:current] = Get-Date; Save-State
            [void](Connect-Next 'MEGA limit')
            $script:speed.Clear()
        }
    } finally { $script:busy = $false }
})
$timer.Start()
[System.Windows.Forms.Application]::Run()
