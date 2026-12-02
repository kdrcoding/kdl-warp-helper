# kdl-warp-helper
# Keeps a big MEGA download (kiwi-dl / kdl) going on Windows:
#   - starts kdl in its own window
#   - when the download stops moving for 60 s, gets a new Cloudflare WARP IP
#   - when kdl crashes, gets a new IP and starts it again (it resumes)
#   - never downloads a finished file twice
#   - quits by itself when everything is downloaded
# Start it with start.bat. Everything else is in the tray icon (bottom right, next to the clock).
param(
    [string]$Link,     # optional: MEGA link (otherwise it asks)
    [string]$Folder    # optional: save folder (otherwise it asks)
)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic

# ---------------- settings you can change ----------------
$Workers     = 16      # parallel connections per file (kdl default is 8)
$StallSec    = 60      # no download for this long = get a new IP
$GraceSec    = 90      # after a new IP or a restart, wait this long before judging again
$MaxIpTries  = 8       # re-register at most this often per new-IP attempt
$MaxRestarts = 50      # safety stop if kdl keeps failing
# ----------------------------------------------------------

$Warp         = Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'
$Here         = $PSScriptRoot
$LogFile      = Join-Path $Here 'helper.log'
$SettingsFile = Join-Path $Here 'last-download.json'
$ResultFile   = Join-Path $Here 'kdl-result.jsonl'
$Title        = 'kdl-warp-helper'

# Only one helper at a time: two would fight over WARP (one deletes the registration while
# the other connects) and two kdl copies would write the same file.
$mutex = New-Object System.Threading.Mutex($false, 'Global\kdl-warp-helper')
if (-not $mutex.WaitOne(0)) {
    [void][System.Windows.Forms.MessageBox]::Show('kdl-warp-helper is already running (shield icon next to the clock).', 'kdl-warp-helper')
    exit 0
}

function Write-Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m" | Add-Content -LiteralPath $LogFile }
function Show-Box($text, $icon = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($text, $Title, 'OK', $icon)
}

# ---------- 1. check the two programs are installed ----------
if (-not (Test-Path -LiteralPath $Warp)) {
    Show-Box "Cloudflare WARP is not installed.`n`nGet it free from https://1.1.1.1 , install it, open it once and press Connect. Then start this again." 'Warning'
    exit 1
}
$KdlCmd = Get-Command kdl -ErrorAction SilentlyContinue
if (-not $KdlCmd) {
    $guess = Join-Path $env:USERPROFILE '.local\bin\kdl.exe'
    if (Test-Path -LiteralPath $guess) { $KdlCmd = Get-Item -LiteralPath $guess }
}
if (-not $KdlCmd) {
    Show-Box "kiwi-dl (kdl) is not installed.`n`nOpen PowerShell and run:`n  irm https://raw.githubusercontent.com/ruizhengu/kiwi-dl/main/install.ps1 | iex`n`nThen start this again." 'Warning'
    exit 1
}
$KdlPath = if ($KdlCmd.Source) { $KdlCmd.Source } else { $KdlCmd.FullName }
if (Get-Process -Name kdl, kiwi-dl -ErrorAction SilentlyContinue) {
    Show-Box "kdl is already running in another window.`n`nClose that window first (the download is kept and continues), then start this again." 'Warning'
    exit 1
}

# ---------- 2. ask for the link and the folder ----------
$last = $null
if (Test-Path -LiteralPath $SettingsFile) { try { $last = Get-Content -LiteralPath $SettingsFile -Raw | ConvertFrom-Json } catch {} }

if (-not $Link) {
    $Link = [Microsoft.VisualBasic.Interaction]::InputBox(
        "Paste the MEGA link (file or folder).`n`nExample: https://mega.nz/folder/XXXX#YYYY",
        $Title, $(if ($last) { $last.link } else { '' }))
}
$Link = "$Link".Trim()
if (-not $Link) { exit 0 }   # user pressed Cancel
if ($Link -notmatch '^https://mega\.(nz|io|co\.nz)/') {
    Show-Box "That does not look like a MEGA link:`n$Link" 'Warning'
    exit 1
}

if (-not $Folder) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Where should the download be saved? (pick the same folder to continue an old download)'
    $dlg.SelectedPath = $(if ($last -and (Test-Path -LiteralPath $last.folder)) { $last.folder } else { Join-Path $env:USERPROFILE 'Downloads' })
    if ($dlg.ShowDialog() -ne 'OK') { exit 0 }
    $Folder = $dlg.SelectedPath
}
New-Item -ItemType Directory -Force -Path $Folder | Out-Null
@{ link = $Link; folder = $Folder } | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile

# ---------- helpers ----------
function Get-Ip4 {
    try {
        $t = (Invoke-WebRequest 'https://1.1.1.1/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 10).Content
        (($t -split "`n") | Where-Object { $_ -match '^ip=' }) -replace '^ip=', ''
    } catch { $null }
}

# Files that are already complete (no kdl resume file next to them) are skipped on every
# (re)start, because kdl would otherwise download them again as "name (1).ext".
function Get-SkipArgs {
    $skip = @()
    Get-ChildItem -LiteralPath $Folder -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '\.(mbstate|mbclaim|lock)$' -and -not (Test-Path -LiteralPath "$($_.FullName).mbstate") } |
        ForEach-Object {
            $glob = $_.Name -replace '\[', '[[]' -replace '(?<!\[)\]', '[]]' -replace '\*', '[*]' -replace '\?', '[?]'
            $skip += '-X'; $skip += $glob
        }
    , $skip
}

# All processes started for kdl (the window, kdl.exe and its Python children).
function Get-TreeIds([int]$rootId) {
    $all = Get-CimInstance Win32_Process
    $ids = [System.Collections.Generic.HashSet[int]]::new()
    [void]$ids.Add($rootId)
    do {
        $added = 0
        foreach ($p in $all) { if ($ids.Contains([int]$p.ParentProcessId) -and $ids.Add([int]$p.ProcessId)) { $added++ } }
    } while ($added)
    @{ all = $all; ids = $ids }
}

# Bytes written + CPU seconds of the kdl processes (to see if it is working).
function Get-Activity {
    if (-not $script:proc -or $script:proc.HasExited) { return $null }
    $t = Get-TreeIds $script:proc.Id
    $tree = $t.all | Where-Object { $t.ids.Contains([int]$_.ProcessId) }
    $cpu = ($tree | ForEach-Object { (Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue).CPU } | Measure-Object -Sum).Sum
    @{ bytes = ($tree | Measure-Object WriteTransferCount -Sum).Sum; cpu = $cpu }
}

function Start-Kdl {
    $skip = Get-SkipArgs
    $parts = @("& '$KdlPath'", "'$($Link -replace "'", "''")'", '-o', "'$($Folder -replace "'", "''")'", '-w', $Workers)
    for ($i = 0; $i -lt $skip.Count; $i += 2) { $parts += '-X'; $parts += "'$($skip[$i + 1] -replace "'", "''")'" }
    # --json: progress still shows in the window, and kdl's result lines go to a file we can read.
    Remove-Item -LiteralPath $ResultFile -ErrorAction SilentlyContinue
    $cmd = ($parts -join ' ') + " --json 1> '$($ResultFile -replace "'", "''")'; exit `$LASTEXITCODE"
    $script:proc = Start-Process powershell -ArgumentList '-NoProfile', '-Command', $cmd -PassThru
    $script:starts++
    $script:graceTill = (Get-Date).AddSeconds($GraceSec)
    $script:lastMove = Get-Date
    $script:last = $null
    Write-Log "kdl started (start $script:starts, skipping $($skip.Count / 2) finished file(s))"
}

function Stop-Kdl {
    if ($script:proc -and -not $script:proc.HasExited) {
        & taskkill.exe /PID $script:proc.Id /T /F | Out-Null
    }
}

# A fresh free WARP registration gets a new exit IP. A plain off/on keeps the same one,
# and sometimes the same IP comes back, so it tries again until it really changes.
function Invoke-NewIp($why) {
    $icon.Text = 'Getting a new IP...'
    $old = Get-Ip4
    $new = $null
    for ($try = 1; $try -le $MaxIpTries; $try++) {
        & $Warp disconnect | Out-Null
        & $Warp registration delete | Out-Null
        Start-Sleep -Seconds (2 * $try)
        & $Warp registration new | Out-Null
        & $Warp mode warp | Out-Null
        & $Warp connect | Out-Null
        Start-Sleep -Seconds 8
        $new = Get-Ip4
        if ($new -and $new -ne $old) { break }
        Write-Log "  try $try still $new, trying again"
    }
    $script:refreshes++
    $script:graceTill = (Get-Date).AddSeconds($GraceSec)
    if ($new -eq $old) {
        # WARP has only a few IPs per location. Don't hammer it: wait 10 minutes, kdl keeps retrying.
        Write-Log "  no new IP after $MaxIpTries tries (WARP keeps giving $old); next try in 10 min"
        $script:graceTill = (Get-Date).AddMinutes(10)
    }
    $script:lastMove = Get-Date
    Write-Log "new IP $script:refreshes ($why): $old -> $new"
}

function Stop-Helper($balloonTitle, $text, [switch]$KillKdl) {
    if ($timer) { $timer.Stop() }
    if ($KillKdl) { Stop-Kdl }
    & $Warp connect | Out-Null   # leave WARP on
    Write-Log "STOP: $text"
    $icon.ShowBalloonTip(10000, $balloonTitle, $text, [System.Windows.Forms.ToolTipIcon]::Info)
    Start-Sleep -Seconds 8
    $icon.Visible = $false
    $icon.Dispose()
    [System.Windows.Forms.Application]::Exit()
}

# ---------- 3. tray icon ----------
$icon = New-Object System.Windows.Forms.NotifyIcon
$icon.Icon = [System.Drawing.SystemIcons]::Shield
$icon.Text = $Title
$icon.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$null = $menu.Items.Add('New IP now', $null, { Invoke-NewIp 'by you' })
$null = $menu.Items.Add('Open download folder', $null, { Start-Process explorer.exe $Folder })
$null = $menu.Items.Add('Open log', $null, { Start-Process notepad.exe $LogFile })
$null = $menu.Items.Add('-')
$null = $menu.Items.Add('Stop (you can continue later)', $null, { Stop-Helper $Title 'Stopped. Start again with the same link and folder to continue.' -KillKdl })
$icon.ContextMenuStrip = $menu

$script:refreshes = 0
$script:starts = 0
$script:busy = $false
$script:proc = $null

# ---------- 4. start ----------
& $Warp mode warp | Out-Null      # full tunnel: DNS-only mode never changes the IP
& $Warp connect | Out-Null
Start-Sleep -Seconds 3
Write-Log "started: folder '$Folder', IP $(Get-Ip4)"
Start-Kdl

function Invoke-Tick {
    if ($script:proc.HasExited) {
        $code = $script:proc.ExitCode
        $result = Get-Content -LiteralPath $ResultFile -Raw -ErrorAction SilentlyContinue
        # Every file was already finished and skipped: kdl says "matched no files". That is done too.
        $allSkipped = $code -ne 0 -and $result -match 'matched no files'
        if ($code -eq 0 -or $allSkipped) {
            Start-Process explorer.exe $Folder
            Stop-Helper 'Download finished' "Everything is downloaded to:`n$Folder"
            return
        }
        if ($code -eq 2) {
            Stop-Helper $Title 'kdl did not accept the link or options. Check the link and try again.'
            return
        }
        if ($script:starts -ge $MaxRestarts) {
            Stop-Helper $Title "kdl failed $MaxRestarts times, giving up. Look at helper.log."
            return
        }
        $why = ([regex]::Matches("$result", '"error": "([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) -join '; '
        Write-Log "kdl stopped with code $code before the download was done: $why"
        Invoke-NewIp "kdl stopped"
        Start-Kdl
        return
    }

    $a = Get-Activity
    if ($null -eq $a) { return }
    if ($null -eq $script:last) { $script:last = $a; return }
    $bytes = [math]::Max(0, $a.bytes - $script:last.bytes)
    $cpu = $a.cpu - $script:last.cpu
    $script:last = $a
    # Moving = data written, or busy CPU (kdl checks the part already on disk before it resumes).
    if ($bytes -ge 256KB -or $cpu -ge 5) { $script:lastMove = Get-Date }
    $idle = [int]((Get-Date) - $script:lastMove).TotalSeconds

    if ((Get-Date) -ge $script:graceTill -and $idle -ge $StallSec) {
        Invoke-NewIp "no download for $idle s"
        return
    }
    $speed = [math]::Round($bytes / 10 / 1MB, 1)
    $text = "$speed MB/s | idle ${idle}s | new IPs $script:refreshes"
    $icon.Text = $text.Substring(0, [math]::Min(63, $text.Length))
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 10000
$timer.Add_Tick({
    if ($script:busy) { return }
    $script:busy = $true
    try { Invoke-Tick } finally { $script:busy = $false }
})

$icon.ShowBalloonTip(6000, "$Title is running", 'Watching your MEGA download. New IP when it stalls, restarts kdl if it stops, quits when done.', [System.Windows.Forms.ToolTipIcon]::Info)
$timer.Start()
[System.Windows.Forms.Application]::Run()
