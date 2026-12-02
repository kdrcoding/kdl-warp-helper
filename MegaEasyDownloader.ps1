# MEGA Easy Downloader
# One window: paste a MEGA link, pick a folder, press Download.
# Has its own download engine (MegaEngine.cs, next to this file): many connections at once,
# resumes after crashes, never downloads a finished file twice, checks every finished file
# with MEGA's own checksum, and tells you what to do when MEGA's limit is hit.
# Start it with "Start MEGA Easy Downloader.bat".
param(
    [switch]$Screenshot, [string]$ShotState,       # used only to make the README pictures
    [string]$TestLink, [string]$TestFolder,        # used only for automatic tests (window off-screen)
    [switch]$Continue                              # open normally and press Download at once (last link + folder)
)
$Test = [bool]$TestLink
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Native -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][Native.Dpi]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------- settings you can change ----------------
$Workers     = 16   # parallel connections per file
$MaxRestarts = 50   # give up after this many network errors in a row
# ----------------------------------------------------------

$AppName      = 'MEGA Easy Downloader'
$Here         = $PSScriptRoot
$DataDir      = Join-Path $env:LOCALAPPDATA 'MegaEasyDownloader'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$SettingsFile = Join-Path $DataDir 'settings.json'
$LogFile      = Join-Path $DataDir 'app.log'
$EngineLog    = Join-Path $DataDir 'engine.log'
$EngineStatus = Join-Path $DataDir 'engine-status.txt'
$Warp         = Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'
$ProtonExe    = Join-Path $env:ProgramFiles 'Proton\VPN\ProtonVPN.Launcher.exe'
$ProtonUrl    = 'https://protonvpn.com/download'
$WarpUrl      = 'https://one.one.one.one/'
$WireGuardExe = Join-Path $env:ProgramFiles 'WireGuard\wireguard.exe'
$AutoSwitch   = Join-Path $Here 'Start Proton Auto Switch.bat'

# Only one copy of the app at a time.
$mutex = New-Object System.Threading.Mutex($false, 'Global\MegaEasyDownloader')
if (-not $Screenshot -and -not $TestLink -and -not $mutex.WaitOne(0)) {
    [void][System.Windows.Forms.MessageBox]::Show("$AppName is already open.", $AppName)
    exit 0
}

function Write-Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m" | Add-Content -LiteralPath $LogFile }

# ---------------- the download engine ----------------
try {
    if (-not ('EasyMega.Engine' -as [type])) {
        Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $Here 'MegaEngine.cs'))) -ReferencedAssemblies System.Web.Extensions
    }
} catch {
    [void][System.Windows.Forms.MessageBox]::Show("The file MegaEngine.cs is missing or damaged. Download the app again.`n`n$($_.Exception.Message)", $AppName, 'OK', 'Error')
    exit 1
}

function Format-Size([double]$b) {
    if ($b -ge 1GB) { '{0:N2} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) }
}
function Format-Time([double]$sec) {
    if ($sec -lt 60) { return 'less than a minute' }
    $t = [TimeSpan]::FromSeconds($sec)
    if ($t.TotalHours -ge 1) { '{0} h {1} min' -f [int][math]::Floor($t.TotalHours), $t.Minutes } else { '{0} min' -f $t.Minutes }
}

# ---------------- look ----------------
$g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$S = $g0.DpiX / 96.0
$g0.Dispose()
function P([double]$v) { [int][math]::Round($v * $S) }

$C = @{
    Bg = [System.Drawing.Color]::FromArgb(24, 24, 27); Card = [System.Drawing.Color]::FromArgb(39, 39, 42)
    Line = [System.Drawing.Color]::FromArgb(63, 63, 70); Text = [System.Drawing.Color]::FromArgb(244, 244, 245)
    Dim = [System.Drawing.Color]::FromArgb(161, 161, 170); Accent = [System.Drawing.Color]::FromArgb(217, 39, 46)
    Blue = [System.Drawing.Color]::FromArgb(56, 189, 248); Ok = [System.Drawing.Color]::FromArgb(74, 222, 128)
    Warn = [System.Drawing.Color]::FromArgb(250, 204, 21); Err = [System.Drawing.Color]::FromArgb(248, 113, 113)
    Btn = [System.Drawing.Color]::FromArgb(63, 63, 70)
}
$FontUI    = New-Object System.Drawing.Font('Segoe UI', 10)
$FontSmall = New-Object System.Drawing.Font('Segoe UI', 9)
$FontBold  = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 16)
$FontBig   = New-Object System.Drawing.Font('Segoe UI Semibold', 12)

function New-Label($text, $x, $y, $w, $h, $font = $FontUI, $color = $C.Text) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point((P $x), (P $y)); $l.Size = New-Object System.Drawing.Size((P $w), (P $h))
    $l.Font = $font; $l.ForeColor = $color; $l.BackColor = [System.Drawing.Color]::Transparent
    $l
}
function New-Button($text, $x, $y, $w, $h, $back = $C.Btn) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Object System.Drawing.Point((P $x), (P $y)); $b.Size = New-Object System.Drawing.Size((P $w), (P $h))
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.BackColor = $back; $b.ForeColor = $C.Text
    $b.Font = $FontUI; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b
}
function New-Box($x, $y, $w, $h) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point((P $x), (P $y)); $t.Size = New-Object System.Drawing.Size((P $w), (P $h))
    $t.BackColor = $C.Card; $t.ForeColor = $C.Text; $t.BorderStyle = 'FixedSingle'; $t.Font = $FontUI
    $t
}

# ---------------- window ----------------
$form = New-Object System.Windows.Forms.Form
$form.Text = $AppName
$form.ClientSize = New-Object System.Drawing.Size((P 640), (P 556))
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'; $form.BackColor = $C.Bg; $form.ForeColor = $C.Text
$form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $PSHOME 'powershell.exe'))
if ($Screenshot) { $form.ShowInTaskbar = $false }
# dark title bar on Windows 10/11 (ignored on older Windows)
Add-Type -Namespace Native -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);'
$form.Add_HandleCreated({ $dark = 1; [void][Native.Dwm]::DwmSetWindowAttribute($form.Handle, 20, [ref]$dark, 4) })

$form.Controls.Add((New-Label $AppName 24 16 500 34 $FontTitle))
$lblSub = New-Label 'Paste a MEGA link, pick a folder, press Download.' 24 50 590 22 $FontSmall $C.Dim
$form.Controls.Add($lblSub)

$lblLink = New-Label '1.  MEGA link' 24 88 300 22 $FontBold
$form.Controls.Add($lblLink)
$tbLink = New-Box 24 114 498 30
$form.Controls.Add($tbLink)
$btnPaste = New-Button 'Paste' 530 113 86 30
$form.Controls.Add($btnPaste)

$lblFolder = New-Label '2.  Save to' 24 156 300 22 $FontBold
$form.Controls.Add($lblFolder)
$tbFolder = New-Box 24 182 498 30
$tbFolder.ReadOnly = $true
$form.Controls.Add($tbFolder)
$btnFolder = New-Button 'Choose...' 530 181 86 30
$form.Controls.Add($btnFolder)

$btnGo = New-Button 'Download' 24 228 592 44 $C.Accent
$btnGo.Font = $FontBig
$form.Controls.Add($btnGo)

# progress card
$card = New-Object System.Windows.Forms.Panel
$card.Location = New-Object System.Drawing.Point((P 24), (P 288)); $card.Size = New-Object System.Drawing.Size((P 592), (P 112))
$card.BackColor = $C.Card
$form.Controls.Add($card)
$lblPct = New-Label 'Ready' 16 12 560 26 $FontBig
$card.Controls.Add($lblPct)
$bar = New-Object System.Windows.Forms.Panel
$bar.Location = New-Object System.Drawing.Point((P 16), (P 44)); $bar.Size = New-Object System.Drawing.Size((P 560), (P 12))
$bar.BackColor = $C.Line
$script:barFrac = 0.0; $script:barColor = $C.Blue
$bar.Add_Paint({
    param($ctl, $pe)
    $fillW = [int]($ctl.Width * $script:barFrac)
    if ($fillW -gt 0) {
        $br = New-Object System.Drawing.SolidBrush($script:barColor)
        $pe.Graphics.FillRectangle($br, 0, 0, $fillW, $ctl.Height); $br.Dispose()
    }
})
$card.Controls.Add($bar)
$lblStats = New-Label '' 16 62 560 20 $FontSmall $C.Dim
$card.Controls.Add($lblStats)
$lblFile = New-Label '' 16 84 560 20 $FontSmall $C.Dim
$card.Controls.Add($lblFile)

# status / help card
$help = New-Object System.Windows.Forms.Panel
$help.Location = New-Object System.Drawing.Point((P 24), (P 412)); $help.Size = New-Object System.Drawing.Size((P 592), (P 92))
$help.BackColor = $C.Card
$form.Controls.Add($help)
$lblHelpTitle = New-Label '' 16 10 560 22 $FontBold
$help.Controls.Add($lblHelpTitle)
$lblHelp = New-Label '' 16 34 560 22 $FontSmall $C.Dim
$help.Controls.Add($lblHelp)
$btnH1 = New-Button '' 16 56 180 28
$btnH2 = New-Button '' 204 56 180 28
$btnH3 = New-Button '' 392 56 184 28
foreach ($b in $btnH1, $btnH2, $btnH3) { $b.Font = $FontSmall; $b.Visible = $false; $help.Controls.Add($b) }

# settings row: Auto Switch on/off + how slow is "too slow"
$opts = New-Object System.Windows.Forms.Panel
$opts.Location = New-Object System.Drawing.Point((P 24), (P 514)); $opts.Size = New-Object System.Drawing.Size((P 592), (P 30))
$opts.BackColor = $C.Bg
$form.Controls.Add($opts)
$cbAuto = New-Object System.Windows.Forms.CheckBox
$cbAuto.Text = 'Auto switch server when MEGA limits or speed is below'
$cbAuto.Location = New-Object System.Drawing.Point(0, (P 4)); $cbAuto.Size = New-Object System.Drawing.Size((P 372), (P 24))
$cbAuto.Font = $FontSmall; $cbAuto.ForeColor = $C.Text; $cbAuto.FlatStyle = 'Flat'; $cbAuto.Cursor = [System.Windows.Forms.Cursors]::Hand
$opts.Controls.Add($cbAuto)
$numSlow = New-Object System.Windows.Forms.NumericUpDown
$numSlow.Location = New-Object System.Drawing.Point((P 374), (P 4)); $numSlow.Size = New-Object System.Drawing.Size((P 56), (P 24))
$numSlow.DecimalPlaces = 1; $numSlow.Increment = 0.5; $numSlow.Minimum = 0.1; $numSlow.Maximum = 100; $numSlow.Value = 1
$numSlow.BackColor = $C.Card; $numSlow.ForeColor = $C.Text; $numSlow.Font = $FontSmall; $numSlow.BorderStyle = 'FixedSingle'
$opts.Controls.Add($numSlow)
$opts.Controls.Add((New-Label 'MB/s' 436 7 60 20 $FontSmall $C.Dim))
$script:h1 = $null; $script:h2 = $null; $script:h3 = $null
$btnH1.Add_Click({ if ($script:h1) { & $script:h1 } })
$btnH2.Add_Click({ if ($script:h2) { & $script:h2 } })
$btnH3.Add_Click({ if ($script:h3) { & $script:h3 } })

function Set-Help($title, $text, $color, $b1, $a1, $b2, $a2, $b3, $a3) {
    $lblHelpTitle.Text = $title; $lblHelpTitle.ForeColor = $color; $lblHelp.Text = $text
    $btnH1.Text = "$b1"; $btnH1.Visible = [bool]$b1; $script:h1 = $a1
    $btnH2.Text = "$b2"; $btnH2.Visible = [bool]$b2; $script:h2 = $a2
    $btnH3.Text = "$b3"; $btnH3.Visible = [bool]$b3; $script:h3 = $a3
}
function Set-Bar([double]$frac, $color) {
    $script:barFrac = [math]::Max(0.0, [math]::Min(1.0, $frac))   # 0.0/1.0: with 0/1 PowerShell rounds to whole numbers
    if ($color) { $script:barColor = $color }
    $bar.Invalidate()
}

# ---------------- fold the link + folder away while downloading ----------------
# While a download runs, only the Stop button, the progress and the help card stay visible;
# everything slides up and the window gets shorter. It comes back when the download ends.
$InputControls = @($lblLink, $tbLink, $btnPaste, $lblFolder, $tbFolder, $btnFolder)
$MovingControls = @($btnGo, $card, $help, $opts)
$FoldBy = P 140
$script:folded = $false
$script:foldStep = 0
$foldTimer = New-Object System.Windows.Forms.Timer
$foldTimer.Interval = 15
$foldTimer.Add_Tick({
    $steps = 8
    $dir = if ($script:folded) { 1 } else { -1 }   # folding moves things up
    $script:foldStep++
    $d = [int][math]::Round($FoldBy * $script:foldStep / $steps) - [int][math]::Round($FoldBy * ($script:foldStep - 1) / $steps)
    foreach ($c in $MovingControls) { $c.Top -= $dir * $d }
    $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $dir * $d))
    if ($script:foldStep -ge $steps) {
        $foldTimer.Stop()
        if (-not $script:folded) { foreach ($c in $InputControls) { $c.Visible = $true } }
    }
})
function Set-Folded([bool]$fold, [bool]$animate = $true) {
    if ($fold -eq $script:folded) { return }
    $foldTimer.Stop()
    # finish a half-done slide first
    if ($script:foldStep -gt 0 -and $script:foldStep -lt 8) {
        $dir = if ($script:folded) { 1 } else { -1 }
        $rest = $FoldBy - [int][math]::Round($FoldBy * $script:foldStep / 8)
        foreach ($c in $MovingControls) { $c.Top -= $dir * $rest }
        $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $dir * $rest))
        if (-not $script:folded) { foreach ($c in $InputControls) { $c.Visible = $true } }
    }
    $script:folded = $fold
    $script:foldStep = 0
    if ($fold) {
        foreach ($c in $InputControls) { $c.Visible = $false }
        $lblSub.Text = 'Saving to: ' + $tbFolder.Text
    } else {
        $lblSub.Text = 'Paste a MEGA link, pick a folder, press Download.'
    }
    if ($animate) { $foldTimer.Start() }
    else {
        $dir = if ($fold) { 1 } else { -1 }
        foreach ($c in $MovingControls) { $c.Top -= $dir * $FoldBy }
        $form.ClientSize = New-Object System.Drawing.Size($form.ClientSize.Width, ($form.ClientSize.Height - $dir * $FoldBy))
        $script:foldStep = 8
        if (-not $fold) { foreach ($c in $InputControls) { $c.Visible = $true } }
    }
}

# ---------------- actions offered in the help card ----------------
$OpenFolder = { if ($tbFolder.Text -and (Test-Path -LiteralPath $tbFolder.Text)) { Start-Process explorer.exe $tbFolder.Text } }
$OpenProton = {
    if (Test-Path -LiteralPath $ProtonExe) { Start-Process $ProtonExe } else { Start-Process $ProtonUrl }
}
$StartAutoSwitch = { $script:autoAskedAt = [datetime]::MinValue; Start-AutoSwitch }
# Is Proton Auto Switch already running? (it runs as administrator; its lock may be visible but not openable)
function Test-AutoSwitchRunning {
    try { $m = $null; return [System.Threading.Mutex]::TryOpenExisting('Global\MegaProtonAutoSwitch', [ref]$m) }
    catch [System.UnauthorizedAccessException] { return $true }
    catch { return $false }
}
# Starts Auto Switch once (Windows asks Yes/No: it needs admin rights to change VPN servers).
function Start-AutoSwitch {
    if (Test-AutoSwitchRunning) { return }
    if ((Get-Date) -lt $script:autoAskedAt.AddMinutes(10)) { return }   # do not ask again and again
    $script:autoAskedAt = Get-Date
    Write-Log 'starting Proton Auto Switch'
    try { Start-Process -FilePath $AutoSwitch -WindowStyle Hidden } catch {}
}
$script:autoAskedAt = [datetime]::MinValue
function Test-AutoSwitchReady {
    (Test-Path -LiteralPath $WireGuardExe) -and (Test-Path -LiteralPath $AutoSwitch) -and
        (@(Get-ChildItem -LiteralPath (Join-Path $Here 'proton-configs') -Filter *.conf -ErrorAction SilentlyContinue).Count -ge 2)
}
$GetWarp = { Start-Process $WarpUrl }
$NewWarpIp = {
    $ok = [System.Windows.Forms.MessageBox]::Show("Get a new Cloudflare WARP IP now?`n`n- Your PC's internet drops for a few seconds while WARP re-registers.`n- Use only one VPN: disconnect Proton VPN and stop Auto Switch first.`n- WARP has only a few IPs, so sometimes it gives the same one again.", $AppName, 'OKCancel', 'Question')
    if ($ok -ne 'OK') { return }
    $lblHelpTitle.Text = 'Getting a new WARP IP...'; $form.Refresh()
    $old = Get-Ip; $new = $old
    for ($i = 1; $i -le 5 -and $new -eq $old; $i++) {
        & $Warp disconnect | Out-Null; & $Warp registration delete | Out-Null
        Start-Sleep -Seconds (2 * $i)
        & $Warp registration new | Out-Null; & $Warp mode warp | Out-Null; & $Warp connect | Out-Null
        Start-Sleep -Seconds 8
        $new = Get-Ip
    }
    Write-Log "WARP new IP: $old -> $new"
    if ($new -eq $old) {
        [void][System.Windows.Forms.MessageBox]::Show("WARP gave the same IP again ($new). WARP has only a few IPs where you are. Try Proton VPN, or just wait.", $AppName)
    }
}
function Get-Ip {
    try { ((Invoke-WebRequest 'https://1.1.1.1/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 10).Content -split "`n" | Where-Object { $_ -match '^ip=' }) -replace '^ip=', '' } catch { $null }
}

# ---------------- state ----------------
$script:eng = $null
$script:starts = 0
$script:running = $false
$script:samples = New-Object System.Collections.Generic.List[object]
$script:limitShown = $false
$script:userStopped = $false

function Set-Ready {
    Set-Help 'Ready' 'Tip: to continue an old download, use the same link and the same folder as before.' $C.Ok $null $null $null $null $null $null
    $btnGo.Enabled = $true
}

# ---------------- settings ----------------
$saved = $null
if (Test-Path -LiteralPath $SettingsFile) { try { $saved = Get-Content -LiteralPath $SettingsFile -Raw | ConvertFrom-Json } catch {} }
$tbLink.Text = $(if ($saved) { $saved.link } else { '' })
$tbFolder.Text = $(if ($saved -and $saved.folder) { $saved.folder } else { Join-Path $env:USERPROFILE 'Downloads\MEGA' })
function Save-Settings {
    @{ link = $tbLink.Text.Trim(); folder = $tbFolder.Text; autoSwitch = $cbAuto.Checked; slowMBps = [double]$numSlow.Value } |
        ConvertTo-Json | Set-Content -LiteralPath $SettingsFile
}
if ($saved -and $null -ne $saved.autoSwitch) { $cbAuto.Checked = [bool]$saved.autoSwitch }
if ($saved -and $saved.slowMBps) { try { $numSlow.Value = [decimal][math]::Max(0.1, [math]::Min(100.0, [double]$saved.slowMBps)) } catch {} }
$cbAuto.Add_CheckedChanged({
    if ($cbAuto.Checked -and -not (Test-AutoSwitchReady)) {
        $a = [System.Windows.Forms.MessageBox]::Show("Auto Switch needs a one-time setup first:`n`n1. Install WireGuard (free)`n2. Put 2 or more Proton VPN WireGuard files (*.conf) in the proton-configs folder`n`nOpen the step-by-step guide now?", $AppName, 'YesNo', 'Information')
        if ($a -eq 'Yes') { Start-Process 'https://github.com/kdrcoding/mega-easy-downloader#automatic-server-switching-free-no-clicking' }
        $cbAuto.Checked = $false
        return
    }
    if (-not $Screenshot -and -not $Test) { Save-Settings }
    if ($cbAuto.Checked -and $script:running) { $script:autoAskedAt = [datetime]::MinValue; Start-AutoSwitch }
})
$numSlow.Add_ValueChanged({ if (-not $Screenshot -and -not $Test) { Save-Settings } })

$btnPaste.Add_Click({ $t = [System.Windows.Forms.Clipboard]::GetText(); if ($t) { $tbLink.Text = $t.Trim() } })
$btnFolder.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Where should the download be saved?'
    if (Test-Path -LiteralPath $tbFolder.Text) { $d.SelectedPath = $tbFolder.Text }
    if ($d.ShowDialog() -eq 'OK') { $tbFolder.Text = $d.SelectedPath }
})

function Start-Engine {
    $script:eng = New-Object EasyMega.Engine
    $script:eng.Workers = $Workers
    $script:eng.LogPath = $EngineLog
    $script:eng.StatusPath = $EngineStatus
    $script:eng.Start($tbLink.Text.Trim(), $tbFolder.Text)
    $script:starts++
    $script:samples.Clear(); $script:limitShown = $false
    Write-Log "engine started (start $script:starts)"
}

function Stop-Engine {
    if ($script:eng -and $script:eng.IsRunning) {
        $script:eng.Stop()
        $until = (Get-Date).AddSeconds(8)
        while ($script:eng.IsRunning -and (Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    }
}

function Set-Inputs([bool]$on) {
    $tbLink.ReadOnly = -not $on; $btnPaste.Enabled = $on; $btnFolder.Enabled = $on
}

# ---------------- Download / Stop ----------------
$btnGo.Add_Click({
    if ($script:running) {
        $script:userStopped = $true
        $btnGo.Enabled = $false
        Stop-Engine
        Finish-Run 'Stopped' "Nothing is lost. Press Download again (same link, same folder) to continue." $C.Warn
        return
    }
    $link = $tbLink.Text.Trim()
    try { [void][EasyMega.MegaLink]::Parse($link) } catch {
        $why = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        Set-Help 'That is not a full MEGA link' "$why" $C.Err $null $null $null $null $null $null
        return
    }
    New-Item -ItemType Directory -Force -Path $tbFolder.Text | Out-Null
    if (-not $Test) { Save-Settings }   # tests never change your last link and folder
    Set-Inputs $false
    $lblPct.Text = 'Checking the link...'; $lblStats.Text = ''; $lblFile.Text = ''; Set-Bar 0 $C.Blue
    Set-Help 'Reading the file list from MEGA' 'This takes a few seconds.' $C.Blue $null $null $null $null $null $null
    $script:starts = 0; $script:userStopped = $false
    $script:running = $true
    $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn; $btnGo.Enabled = $true
    Set-Folded $true (-not $Test)
    Start-Engine
    if ($cbAuto.Checked -and -not $Test) { Start-AutoSwitch }
    Write-Log "start: '$($tbFolder.Text)'"
    $timer.Start()
})

function Finish-Run($title, $text, $color) {
    $timer.Stop()
    $script:running = $false
    $btnGo.Text = 'Download'; $btnGo.BackColor = $C.Accent; $btnGo.Enabled = $true
    Set-Inputs $true
    Set-Folded $false (-not $Test)
    $lblPct.Text = $title
    Set-Help $title $text $color 'Open folder' $OpenFolder $null $null $null $null
    Write-Log "end: $title"
}

# ---------------- every 2 seconds ----------------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 2000
$script:busy = $false
$timer.Add_Tick({
    if ($script:busy) { return }
    $script:busy = $true
    try { Update-Run } finally { $script:busy = $false }
})

function Show-Downloading {
    Set-Help 'Downloading' 'You can minimize this window. It continues where it stopped if something goes wrong.' $C.Blue 'Open folder' $OpenFolder $null $null $null $null
}

function Update-Run {
    $e = $script:eng
    $state = $e.State
    $total = [double]$e.TotalBytes
    $done = [double]$e.DoneBytes
    $frac = if ($total -gt 0) { $done / $total } else { 0 }

    switch ($state) {
        'listing' { return }
        'done' {
            Set-Bar 1 $C.Ok
            $lblStats.Text = "$(Format-Size $total) downloaded and checked"; $lblFile.Text = ''
            Finish-Run 'Download finished' 'Everything is in your folder and passed MEGA''s file check.' $C.Ok
            if ($Test) { $form.Close(); return }
            [System.Media.SystemSounds]::Asterisk.Play()
            & $OpenFolder
            return
        }
        'stopped' { return }
        'error' {
            Write-Log "engine error: $($e.Message)"
            if ($e.Fatal) { Finish-Run 'Download stopped' $e.Message $C.Err; if ($Test) { $form.Close() }; return }
            if ($script:starts -ge $MaxRestarts) { Finish-Run 'Stopped after too many errors' "Look at the log: $EngineLog" $C.Err; return }
            Set-Help 'Connection problem, starting again' 'Nothing is lost. It continues where it stopped.' $C.Warn 'Open folder' $OpenFolder $null $null $null $null
            Start-Engine
            return
        }
        'verifying' {
            $size = [double]$e.CurrentSize
            $v = if ($size -gt 0) { $e.VerifyDone / $size } else { 0 }
            $lblPct.Text = 'Checking the finished file...  {0:N0}%' -f ($v * 100)
            Set-Bar $v $C.Ok
            $lblStats.Text = 'MEGA''s checksum makes sure the file is not damaged. This reads the whole file once.'
            $lblFile.Text = "File: $($e.CurrentFile)"
            Set-Help 'Almost done' 'Checking the file. Big files take a few minutes.' $C.Ok 'Open folder' $OpenFolder $null $null $null $null
            return
        }
    }

    # speed from the bytes received in the last 30 seconds
    $now = Get-Date
    $script:samples.Add(@{ t = $now; b = [double]$e.NetBytes })
    while ($script:samples.Count -gt 2 -and ($now - $script:samples[0].t).TotalSeconds -gt 30) { $script:samples.RemoveAt(0) }
    $speed = 0
    if ($script:samples.Count -ge 2) {
        $a = $script:samples[0]; $z = $script:samples[$script:samples.Count - 1]
        $dt = ($z.t - $a.t).TotalSeconds
        if ($dt -gt 0) { $speed = [math]::Max(0.0, ($z.b - $a.b) / $dt) }
    }

    $lblPct.Text = '{0:N1}%' -f ($frac * 100)
    Set-Bar $frac $C.Blue
    $left = [math]::Max(0.0, $total - $done)   # 0.0: with 0 PowerShell picks the Int32 overload and fails above 2 GB
    $eta = if ($speed -gt 50KB -and $state -eq 'downloading') { 'about ' + (Format-Time ($left / $speed)) + ' left' } else { '' }
    $lblStats.Text = (@("$(Format-Size $done) of $(Format-Size $total)", $(if ($speed -gt 0 -and $state -eq 'downloading') { "$(Format-Size $speed)/s" }), $eta) | Where-Object { $_ }) -join '   |   '
    $lblFile.Text = if ($e.CurrentFile) { "Now: $($e.CurrentFile)   ($($e.FilesDone) of $($e.FilesTotal) files done)" } else { "$($e.FilesDone) of $($e.FilesTotal) files done" }

    # MEGA's download limit
    if ($state -eq 'quota') {
        if (-not $script:limitShown) { $script:limitShown = $true; Write-Log 'MEGA download limit reached' }
        if ($cbAuto.Checked -and -not $Test) { Start-AutoSwitch }   # not running (closed, or Yes not clicked): ask again, at most every 10 min
        Set-Bar $frac $C.Warn
        $lblPct.Text = '{0:N1}%   paused: MEGA limit' -f ($frac * 100)
        $lblStats.Text = "$(Format-Size $done) of $(Format-Size $total)   |   tries again every 30 seconds"
        $hasProton = Test-Path -LiteralPath $ProtonExe
        $hasWarp = Test-Path -LiteralPath $Warp
        # Three free ways around the limit: Proton Auto Switch, Proton (Change server), Cloudflare WARP (new IP).
        $warpText = if ($hasWarp) { 'New WARP IP' } else { 'Get WARP (free)' }
        $warpAct  = if ($hasWarp) { $NewWarpIp } else { $GetWarp }
        if (Test-AutoSwitchReady) {
            Set-Help 'MEGA download limit reached' 'Free fixes: Auto Switch, Proton Change server, or a new WARP IP. Or just wait.' $C.Warn `
                'Start Auto Switch' $StartAutoSwitch 'Open Proton VPN' $OpenProton $warpText $warpAct
        } else {
            $text = if ($hasProton) { 'Free fixes: Proton VPN (click Change server) or a new WARP IP. Or just wait.' }
                    else { 'Free fixes: Proton VPN (recommended) or Cloudflare WARP give you a new IP. Or just wait.' }
            Set-Help 'MEGA download limit reached' $text $C.Warn `
                $(if ($hasProton) { 'Open Proton VPN' } else { 'Get Proton VPN (free)' }) $OpenProton `
                $warpText $warpAct 'Open folder' $OpenFolder
        }
    } else {
        if ($script:limitShown) { $script:limitShown = $false; Write-Log 'download moving again' }
        Show-Downloading
    }
}

$form.Add_FormClosing({
    param($ctl, $ce)
    if ($script:running -and -not $Screenshot -and -not $Test) {
        $a = [System.Windows.Forms.MessageBox]::Show("Stop the download and close?`n`nNothing is lost: open the app again with the same link and folder to continue.", $AppName, 'YesNo', 'Question')
        if ($a -ne 'Yes') { $ce.Cancel = $true; return }
    }
    Stop-Engine
})

Set-Ready

# Screenshot mode: show a sample state, save the window as a PNG, close. Never downloads.
if ($Screenshot) {
    $form.Add_Shown({
        $tbLink.Text = 'https://mega.nz/folder/AbCdEfGh#K3y-0f-Your-Sh4red-F0lder'
        $tbFolder.Text = 'C:\Users\you\Downloads\MEGA'
        switch ($ShotState) {
            'ready' { Set-Ready }
            'downloading' {
                Set-Folded $true $false
                $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn
                $lblPct.Text = '47.3%'; Set-Bar 0.473 $C.Blue
                $lblStats.Text = '65.10 GB of 137.40 GB   |   14.8 MB/s   |   about 1 h 23 min left'
                $lblFile.Text = 'Now: big-file.7z   (2 of 3 files done)'
                Show-Downloading
            }
            'limit' {
                Set-Folded $true $false
                $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn
                $lblPct.Text = '61.8%   paused: MEGA limit'; Set-Bar 0.618 $C.Warn
                $lblStats.Text = '84.90 GB of 137.40 GB   |   tries again every 30 seconds'
                $lblFile.Text = 'Now: big-file.7z   (2 of 3 files done)'
                Set-Help 'MEGA download limit reached' 'Free fixes: Auto Switch, Proton Change server, or a new WARP IP. Or just wait.' $C.Warn 'Start Auto Switch' {} 'Open Proton VPN' {} 'New WARP IP' {}
            }
            'done' {
                $lblPct.Text = 'Download finished'; Set-Bar 1 $C.Ok
                $lblStats.Text = '137.40 GB downloaded and checked'; $lblFile.Text = ''
                Set-Help 'Download finished' 'Everything is in your folder and passed MEGA''s file check.' $C.Ok 'Open folder' {} $null $null $null $null
            }
        }
        $form.Refresh(); [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 400; [System.Windows.Forms.Application]::DoEvents()
        # PrintWindow with PW_RENDERFULLCONTENT captures the real window, even off-screen.
        Add-Type -Namespace Native -Name Shot -MemberDefinition '[DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);'
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $gr = [System.Drawing.Graphics]::FromImage($bmp); $dc = $gr.GetHdc()
        [void][Native.Shot]::PrintWindow($form.Handle, $dc, 2)
        $gr.ReleaseHdc($dc); $gr.Dispose()
        $out = Join-Path $Here "docs\app-$ShotState.png"
        $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
        $form.Close()
    })
    $form.StartPosition = 'Manual'
    $form.Location = New-Object System.Drawing.Point(-6000, -6000)   # off-screen: never seen
}

if ($Test) {
    $form.ShowInTaskbar = $false; $form.StartPosition = 'Manual'
    $form.Location = New-Object System.Drawing.Point(-6000, -6000)
    $form.Add_Shown({ $tbLink.Text = $TestLink; $tbFolder.Text = $TestFolder; $btnGo.PerformClick() })
}

if ($Continue -and -not $Test -and -not $Screenshot) {
    $form.Add_Shown({ if ($tbLink.Text) { $btnGo.PerformClick() } })
}

[void]$form.ShowDialog()
