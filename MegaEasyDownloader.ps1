# MEGA Easy Downloader
# One window: paste a MEGA link, pick a folder, press Download.
# Uses kiwi-dl (kdl) for the actual download. Shows real progress, resumes after crashes,
# never downloads a finished file twice, and tells you what to do when MEGA's limit is hit.
# Start it with "Start MEGA Easy Downloader.bat".
param(
    [switch]$Screenshot, [string]$ShotState,       # used only to make the README pictures
    [string]$TestLink, [string]$TestFolder         # used only for automatic tests (window off-screen)
)
$Test = [bool]$TestLink
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Namespace Native -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][Native.Dpi]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------- settings you can change ----------------
$Workers     = 16   # parallel connections per file (kdl default is 8)
$MaxRestarts = 50   # give up after this many crashes in a row
# ----------------------------------------------------------

$AppName      = 'MEGA Easy Downloader'
$Here         = $PSScriptRoot
$DataDir      = Join-Path $env:LOCALAPPDATA 'MegaEasyDownloader'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$SettingsFile = Join-Path $DataDir 'settings.json'
$ResultFile   = Join-Path $DataDir 'kdl-result.jsonl'
$ErrFile      = Join-Path $DataDir 'kdl-output.txt'
$InfoFile     = Join-Path $DataDir 'link-info.json'
$LogFile      = Join-Path $DataDir 'app.log'
$KdlLog       = Join-Path $env:LOCALAPPDATA 'kiwi-dl\logs\kiwi-dl.log'
$Warp         = Join-Path $env:ProgramFiles 'Cloudflare\Cloudflare WARP\warp-cli.exe'
$ProtonExe    = Join-Path $env:ProgramFiles 'Proton\VPN\ProtonVPN.Launcher.exe'
$ProtonUrl    = 'https://protonvpn.com/download'
$KiwiInstall  = 'irm https://raw.githubusercontent.com/ruizhengu/kiwi-dl/main/install.ps1 | iex'

# Only one copy of the app at a time.
$mutex = New-Object System.Threading.Mutex($false, 'Global\MegaEasyDownloader')
if (-not $Screenshot -and -not $TestLink -and -not $mutex.WaitOne(0)) {
    [void][System.Windows.Forms.MessageBox]::Show("$AppName is already open.", $AppName)
    exit 0
}

function Write-Log($m) { "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $m" | Add-Content -LiteralPath $LogFile }

function Find-Kiwi {
    foreach ($n in 'kiwi-dl', 'kdl') {
        $c = Get-Command $n -ErrorAction SilentlyContinue
        if ($c) { return $c.Source }
        $p = Join-Path $env:USERPROFILE ".local\bin\$n.exe"
        if (Test-Path -LiteralPath $p) { return $p }
    }
    $null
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
$form.ClientSize = New-Object System.Drawing.Size((P 640), (P 520))
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'; $form.BackColor = $C.Bg; $form.ForeColor = $C.Text
$form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon((Join-Path $PSHOME 'powershell.exe'))
if ($Screenshot) { $form.ShowInTaskbar = $false }
# dark title bar on Windows 10/11 (ignored on older Windows)
Add-Type -Namespace Native -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);'
$form.Add_HandleCreated({ $dark = 1; [void][Native.Dwm]::DwmSetWindowAttribute($form.Handle, 20, [ref]$dark, 4) })

$form.Controls.Add((New-Label $AppName 24 16 500 34 $FontTitle))
$form.Controls.Add((New-Label 'Paste a MEGA link, pick a folder, press Download.' 24 50 560 22 $FontSmall $C.Dim))

$form.Controls.Add((New-Label '1.  MEGA link' 24 88 300 22 $FontBold))
$tbLink = New-Box 24 114 498 30
$form.Controls.Add($tbLink)
$btnPaste = New-Button 'Paste' 530 113 86 30
$form.Controls.Add($btnPaste)

$form.Controls.Add((New-Label '2.  Save to' 24 156 300 22 $FontBold))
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

# ---------------- actions offered in the help card ----------------
$OpenFolder = { if ($tbFolder.Text -and (Test-Path -LiteralPath $tbFolder.Text)) { Start-Process explorer.exe $tbFolder.Text } }
$OpenProton = {
    if (Test-Path -LiteralPath $ProtonExe) { Start-Process $ProtonExe } else { Start-Process $ProtonUrl }
}
$InstallKiwi = {
    Start-Process powershell -ArgumentList '-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', "$KiwiInstall; Write-Host ''; Write-Host 'Done. Close this window and press Check again in $AppName.' -ForegroundColor Green"
}
$CheckAgain = { Update-Setup }
$NewWarpIp = {
    $ok = [System.Windows.Forms.MessageBox]::Show("Get a new Cloudflare WARP IP now?`n`nYour PC's internet drops for a few seconds while WARP re-registers.", $AppName, 'OKCancel', 'Question')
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
    $script:limitSince = $null
}
function Get-Ip {
    try { ((Invoke-WebRequest 'https://1.1.1.1/cdn-cgi/trace' -UseBasicParsing -TimeoutSec 10).Content -split "`n" | Where-Object { $_ -match '^ip=' }) -replace '^ip=', '' } catch { $null }
}

# ---------------- state ----------------
$script:kiwi = Find-Kiwi
$script:proc = $null
$script:files = @()        # from "kiwi-dl info": name + size
$script:total = 0
$script:starts = 0
$script:running = $false
$script:samples = New-Object System.Collections.Generic.List[object]
$script:limitSince = $null
$script:lastWrite = $null
$script:lastMoveAt = Get-Date
$script:userStopped = $false

function Update-Setup {
    $script:kiwi = Find-Kiwi
    if (-not $script:kiwi) {
        Set-Help 'One-time setup: install kiwi-dl' 'kiwi-dl does the actual MEGA download. Click Install, wait until it says Done, then Check again.' $C.Warn 'Install kiwi-dl' $InstallKiwi 'Check again' $CheckAgain $null $null
        $btnGo.Enabled = $false
    } else {
        Set-Help 'Ready' 'Tip: to continue an old download, use the same link and the same folder as before.' $C.Ok $null $null $null $null $null $null
        $btnGo.Enabled = $true
    }
}

# ---------------- settings ----------------
$saved = $null
if (Test-Path -LiteralPath $SettingsFile) { try { $saved = Get-Content -LiteralPath $SettingsFile -Raw | ConvertFrom-Json } catch {} }
$tbLink.Text = $(if ($saved) { $saved.link } else { '' })
$tbFolder.Text = $(if ($saved -and $saved.folder) { $saved.folder } else { Join-Path $env:USERPROFILE 'Downloads\MEGA' })
function Save-Settings { @{ link = $tbLink.Text.Trim(); folder = $tbFolder.Text } | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile }

$btnPaste.Add_Click({ $t = [System.Windows.Forms.Clipboard]::GetText(); if ($t) { $tbLink.Text = $t.Trim() } })
$btnFolder.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Where should the download be saved?'
    if (Test-Path -LiteralPath $tbFolder.Text) { $d.SelectedPath = $tbFolder.Text }
    if ($d.ShowDialog() -eq 'OK') { $tbFolder.Text = $d.SelectedPath }
})

# ---------------- run a hidden command and wait while the window stays alive ----------------
function Invoke-Hidden($exe, [string[]]$argList, $outFile, $errFile, [int]$timeoutSec = 60) {
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $line = (& $q $exe) + ' ' + (($argList | ForEach-Object { & $q $_ }) -join ' ') + ' 1> ' + (& $q $outFile) + ' 2> ' + (& $q $errFile)
    $p = Start-Process cmd.exe -ArgumentList '/s', '/c', ('"' + $line + '"') -WindowStyle Hidden -PassThru
    $until = (Get-Date).AddSeconds($timeoutSec)
    while (-not $p.HasExited -and (Get-Date) -lt $until) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    if (-not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null; return $null }
    $p
}

# ---------------- progress from kdl's own resume files ----------------
$ChunkKb = 128, 256, 384, 512, 640, 768, 896, 1024
function Get-ChunkSize([long]$index, [long]$fileSize) {
    $offset = 0L
    if ($index -lt 8) {
        for ($i = 0; $i -lt $index; $i++) { $offset += $ChunkKb[$i] * 1KB }
        $size = $ChunkKb[$index] * 1KB
    } else {
        $offset = 4608KB + ($index - 8) * 1MB
        $size = 1MB
    }
    [math]::Max(0, [math]::Min($size, $fileSize - $offset))
}
function Get-StateBytes($stateFile, [long]$fileSize) {
    try {
        $fs = [IO.File]::Open($stateFile, 'Open', 'Read', 'ReadWrite, Delete')
        $raw = (New-Object IO.StreamReader($fs)).ReadToEnd(); $fs.Dispose()
        $m = [regex]::Match($raw, '"completed_chunks"\s*:\s*\[([^\]]*)\]')
        if (-not $m.Success -or -not $m.Groups[1].Value.Trim()) { return 0L }
        $idx = $m.Groups[1].Value.Split(',')
        $n = [long]$idx.Count
        $lastIndex = 8 + [math]::Ceiling([math]::Max(0, $fileSize - 4608KB) / 1MB) - 1
        $bytes = [long]$n * 1MB
        foreach ($s in $idx) {   # small first chunks and the short last one
            $i = [long]$s
            if ($i -lt 8 -or $i -ge $lastIndex) { $bytes += (Get-ChunkSize $i $fileSize) - 1MB }
        }
        [math]::Max(0L, $bytes)
    } catch { -1L }
}

$script:fileIndex = @{}
$script:indexAt = [datetime]::MinValue
function Get-Progress {
    if (((Get-Date) - $script:indexAt).TotalSeconds -ge 15) {
        $script:fileIndex = @{}
        Get-ChildItem -LiteralPath $tbFolder.Text -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $script:fileIndex.ContainsKey($_.Name)) { $script:fileIndex[$_.Name] = $_.FullName }
        }
        $script:indexAt = Get-Date
    }
    $done = 0L; $current = $null; $finished = 0
    foreach ($f in $script:files) {
        $path = $script:fileIndex[$f.name]
        if (-not $path) { continue }
        $state = "$path.mbstate"
        if (Test-Path -LiteralPath $state) {
            $b = Get-StateBytes $state $f.size
            if ($b -lt 0) { $b = $script:lastStateBytes[$f.name] } else { $script:lastStateBytes[$f.name] = $b }
            $done += [long]$b
            if (-not $current) { $current = $f.name }
        } elseif (Test-Path -LiteralPath $path) {
            $done += $f.size; $finished++
        }
    }
    @{ done = $done; current = $current; finished = $finished }
}
$script:lastStateBytes = @{}

# Bytes written by the kdl processes (for the speed number).
function Get-Written {
    if (-not $script:proc -or $script:proc.HasExited) { return $null }
    $all = Get-CimInstance Win32_Process
    $ids = [System.Collections.Generic.HashSet[int]]::new(); [void]$ids.Add($script:proc.Id)
    do { $added = 0; foreach ($p in $all) { if ($ids.Contains([int]$p.ParentProcessId) -and $ids.Add([int]$p.ProcessId)) { $added++ } } } while ($added)
    $script:treeIds = $ids
    ($all | Where-Object { $ids.Contains([int]$_.ProcessId) } | Measure-Object WriteTransferCount -Sum).Sum
}

# Did kdl write "waiting for MEGA's transfer quota" in its log recently?
function Test-QuotaWait {
    if (-not (Test-Path -LiteralPath $KdlLog) -or -not $script:treeIds) { return $false }
    try {
        $fs = [IO.File]::Open($KdlLog, 'Open', 'Read', 'ReadWrite, Delete')
        $len = $fs.Length; $fs.Seek([math]::Max(0, $len - 65536), 'Begin') | Out-Null
        $tail = (New-Object IO.StreamReader($fs)).ReadToEnd(); $fs.Dispose()
    } catch { return $false }
    $since = (Get-Date).AddSeconds(-90)
    foreach ($line in ($tail -split "`n")) {
        if ($line -notmatch 'transfer quota|quota exceeded|over quota') { continue }
        $m = [regex]::Match($line, '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d).*?pid=(\d+)')
        if (-not $m.Success) { continue }
        if (-not $script:treeIds.Contains([int]$m.Groups[2].Value)) { continue }
        if ([datetime]::ParseExact($m.Groups[1].Value, 'yyyy-MM-dd HH:mm:ss', $null) -ge $since) { return $true }
    }
    $false
}

# Files already complete in the folder are skipped (kdl would download them again as "name (1)").
function Get-SkipArgs {
    $skip = @()
    Get-ChildItem -LiteralPath $tbFolder.Text -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '\.(mbstate|mbclaim|lock)$' -and -not (Test-Path -LiteralPath "$($_.FullName).mbstate") } |
        Where-Object { $n = $_.Name; $len = $_.Length; $script:files | Where-Object { $_.name -eq $n -and $_.size -eq $len } } |
        ForEach-Object {
            $skip += '-X'
            $skip += ($_.Name -replace '\[', '[[]' -replace '(?<!\[)\]', '[]]' -replace '\*', '[*]' -replace '\?', '[?]')
        }
    , $skip
}

function Start-Kdl {
    $skip = Get-SkipArgs
    $argList = @('download', $tbLink.Text.Trim(), '-o', $tbFolder.Text, '-w', "$Workers", '--json') + $skip
    Remove-Item -LiteralPath $ResultFile, $ErrFile -ErrorAction SilentlyContinue
    $q = { param($s) '"' + ($s -replace '"', '\"') + '"' }
    $line = (& $q $script:kiwi) + ' ' + (($argList | ForEach-Object { & $q $_ }) -join ' ') + ' 1> ' + (& $q $ResultFile) + ' 2> ' + (& $q $ErrFile)
    $script:proc = Start-Process cmd.exe -ArgumentList '/s', '/c', ('"' + $line + '"') -WindowStyle Hidden -PassThru
    $null = $script:proc.Handle   # keep the handle, or ExitCode stays empty after it ends
    $script:starts++
    $script:lastWrite = $null; $script:lastMoveAt = Get-Date; $script:limitSince = $null
    Write-Log "kdl started (start $script:starts, skipping $($skip.Count / 2) finished file(s))"
}

function Stop-Kdl {
    if ($script:proc -and -not $script:proc.HasExited) { & taskkill.exe /PID $script:proc.Id /T /F | Out-Null }
}

function Set-Inputs([bool]$on) {
    $tbLink.ReadOnly = -not $on; $btnPaste.Enabled = $on; $btnFolder.Enabled = $on
}

# ---------------- Download / Stop ----------------
$btnGo.Add_Click({
    if ($script:running) {
        $script:userStopped = $true
        Stop-Kdl
        Finish-Run 'Stopped' "Nothing is lost. Press Download again (same link, same folder) to continue." $C.Warn
        return
    }
    $link = $tbLink.Text.Trim()
    if ($link -notmatch '^https://mega\.(nz|io|co\.nz)/') {
        Set-Help 'That is not a MEGA link' 'It should start with https://mega.nz/ . Copy the whole link, including the part after #.' $C.Err $null $null $null $null $null $null
        return
    }
    if (Get-CimInstance Win32_Process -Filter "Name='kdl.exe' OR Name='kiwi-dl.exe'" | Where-Object { $_.CommandLine -like "*$($tbFolder.Text)*" }) {
        Set-Help 'Already downloading into this folder' 'Another kdl window is downloading into the same folder. Close it first (nothing is lost).' $C.Err $null $null $null $null $null $null
        return
    }
    New-Item -ItemType Directory -Force -Path $tbFolder.Text | Out-Null
    Save-Settings
    Set-Inputs $false
    $btnGo.Enabled = $false
    $lblPct.Text = 'Checking the link...'; $lblStats.Text = ''; $lblFile.Text = ''; Set-Bar 0 $C.Blue
    Set-Help 'Reading the file list from MEGA' 'This takes a few seconds.' $C.Blue $null $null $null $null $null $null

    $p = Invoke-Hidden $script:kiwi @('info', $link, '--json') $InfoFile $ErrFile 90
    $info = $null
    try { $info = Get-Content -LiteralPath $InfoFile -Raw | ConvertFrom-Json } catch {}
    if (-not $p -or -not $info) {
        $why = (Get-Content -LiteralPath $ErrFile -Raw -ErrorAction SilentlyContinue) -replace '\s+', ' '
        $btnGo.Enabled = $true; Set-Inputs $true
        $lblPct.Text = 'Could not read the link'
        Set-Help 'MEGA did not accept this link' ("Check the link is complete (with the part after #). " + $why.Substring(0, [math]::Min(140, $why.Length))) $C.Err $null $null $null $null $null $null
        return
    }
    if ($info.files) { $script:files = @($info.files | ForEach-Object { @{ name = (Split-Path $_.path -Leaf); size = [long]$_.size } }) }
    else { $script:files = @(@{ name = $info.name; size = [long]$info.size }) }
    $script:total = [long](($script:files | ForEach-Object { $_.size } | Measure-Object -Sum).Sum)
    Write-Log "start: $($script:files.Count) file(s), $(Format-Size $script:total) into '$($tbFolder.Text)'"

    $script:starts = 0; $script:userStopped = $false; $script:samples.Clear(); $script:indexAt = [datetime]::MinValue
    $script:running = $true
    $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn; $btnGo.Enabled = $true
    Set-Help 'Downloading' 'You can minimize this window. It continues where it stopped if something goes wrong.' $C.Blue 'Open folder' $OpenFolder $null $null $null $null
    Start-Kdl
    $timer.Start()
})

function Finish-Run($title, $text, $color) {
    $timer.Stop()
    $script:running = $false
    $btnGo.Text = 'Download'; $btnGo.BackColor = $C.Accent; $btnGo.Enabled = $true
    Set-Inputs $true
    $lblPct.Text = $title
    Set-Help $title $text $color 'Open folder' $OpenFolder $null $null $null $null
    Write-Log "end: $title"
}

# ---------------- every 3 seconds ----------------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$script:busy = $false
$timer.Add_Tick({
    if ($script:busy) { return }
    $script:busy = $true
    try { Update-Run } finally { $script:busy = $false }
})

function Update-Run {
    $prog = Get-Progress
    $frac = if ($script:total -gt 0) { $prog.done / $script:total } else { 0 }

    if ($script:proc.HasExited) {
        $code = $script:proc.ExitCode
        $result = Get-Content -LiteralPath $ResultFile -Raw -ErrorAction SilentlyContinue
        if ($code -eq 0 -or ($result -match 'matched no files')) {
            Set-Bar 1 $C.Ok
            $lblStats.Text = "$(Format-Size $script:total) downloaded"; $lblFile.Text = ''
            Finish-Run 'Download finished' "Everything is in your folder." $C.Ok
            if ($Test) { $form.Close(); return }
            [System.Media.SystemSounds]::Asterisk.Play()
            & $OpenFolder
            return
        }
        if ($code -eq 2) {
            Finish-Run 'kdl did not accept the link' 'Check the link and try again.' $C.Err
            return
        }
        if ($script:starts -ge $MaxRestarts) {
            Finish-Run 'Stopped after too many errors' "Look at the log: $LogFile" $C.Err
            return
        }
        $why = ([regex]::Matches("$result", '"error": "([^"]*)"') | ForEach-Object { $_.Groups[1].Value }) -join '; '
        Write-Log "kdl stopped (code $code): $why"
        Set-Help 'Connection dropped, starting again' 'Nothing is lost. It continues where it stopped.' $C.Warn 'Open folder' $OpenFolder $null $null $null $null
        Start-Sleep -Seconds 3
        Start-Kdl
        return
    }

    # speed
    $w = Get-Written
    $now = Get-Date
    if ($null -ne $w) {
        if ($null -ne $script:lastWrite -and ($w - $script:lastWrite) -ge 256KB) { $script:lastMoveAt = $now }
        $script:lastWrite = $w
        $script:samples.Add(@{ t = $now; b = [double]$w })
        while ($script:samples.Count -gt 2 -and ($now - $script:samples[0].t).TotalSeconds -gt 30) { $script:samples.RemoveAt(0) }
    }
    $speed = 0
    if ($script:samples.Count -ge 2) {
        $a = $script:samples[0]; $z = $script:samples[$script:samples.Count - 1]
        $dt = ($z.t - $a.t).TotalSeconds
        if ($dt -gt 0) { $speed = [math]::Max(0.0, ($z.b - $a.b) / $dt) }
    }
    if ((($now - $script:lastMoveAt).TotalSeconds) -gt 20) { $speed = 0 }

    $lblPct.Text = '{0:N1}%' -f ($frac * 100)
    Set-Bar $frac $C.Blue
    $left = [math]::Max(0, $script:total - $prog.done)
    $eta = if ($speed -gt 50KB) { 'about ' + (Format-Time ($left / $speed)) + ' left' } else { '' }
    $lblStats.Text = (@("$(Format-Size $prog.done) of $(Format-Size $script:total)", $(if ($speed -gt 0) { "$(Format-Size $speed)/s" }), $eta) | Where-Object { $_ }) -join '   |   '
    $lblFile.Text = if ($prog.current) { "Now: $($prog.current)   ($($prog.finished) of $($script:files.Count) files done)" } else { "$($prog.finished) of $($script:files.Count) files done" }

    # MEGA's download limit
    $stalled = ($now - $script:lastMoveAt).TotalSeconds -gt 20
    if ($stalled -and (Test-QuotaWait)) {
        if (-not $script:limitSince) { $script:limitSince = $now; Write-Log 'MEGA download limit reached' }
        Set-Bar $frac $C.Warn
        $lblPct.Text = '{0:N1}%   paused: MEGA limit' -f ($frac * 100)
        $hasProton = Test-Path -LiteralPath $ProtonExe
        $hasWarp = Test-Path -LiteralPath $Warp
        $text = if ($hasProton) { 'Open Proton VPN and click Change server. It continues by itself. Or just wait.' }
                else { 'Free fix: install Proton VPN, connect, it continues by itself. Or just wait.' }
        Set-Help 'MEGA download limit reached' $text $C.Warn `
            $(if ($hasProton) { 'Open Proton VPN' } else { 'Get Proton VPN (free)' }) $OpenProton `
            $(if ($hasWarp) { 'New WARP IP' } else { $null }) $(if ($hasWarp) { $NewWarpIp } else { $null }) `
            'Open folder' $OpenFolder
    } elseif ($script:limitSince -and -not $stalled) {
        $script:limitSince = $null
        Write-Log 'download moving again'
        Set-Help 'Downloading' 'You can minimize this window. It continues where it stopped if something goes wrong.' $C.Blue 'Open folder' $OpenFolder $null $null $null $null
    }
}

$form.Add_FormClosing({
    param($ctl, $ce)
    if ($script:running -and -not $Screenshot -and -not $Test) {
        $a = [System.Windows.Forms.MessageBox]::Show("Stop the download and close?`n`nNothing is lost: open the app again with the same link and folder to continue.", $AppName, 'YesNo', 'Question')
        if ($a -ne 'Yes') { $ce.Cancel = $true; return }
        Stop-Kdl
    }
})

Update-Setup

# Screenshot mode: show a sample state, save the window as a PNG, close. Never downloads.
if ($Screenshot) {
    $form.Add_Shown({
        $tbLink.Text = 'https://mega.nz/folder/AbCdEfGh#K3y-0f-Your-Sh4red-F0lder'
        $tbFolder.Text = 'C:\Users\you\Downloads\MEGA'
        switch ($ShotState) {
            'ready' { Set-Help 'Ready' 'Tip: to continue an old download, use the same link and the same folder as before.' $C.Ok $null $null $null $null $null $null }
            'downloading' {
                $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn
                $lblPct.Text = '47.3%'; Set-Bar 0.473 $C.Blue
                $lblStats.Text = '65.10 GB of 137.40 GB   |   14.8 MB/s   |   about 1 h 23 min left'
                $lblFile.Text = 'Now: big-file.7z   (2 of 3 files done)'
                Set-Help 'Downloading' 'You can minimize this window. It continues where it stopped if something goes wrong.' $C.Blue 'Open folder' {} $null $null $null $null
            }
            'limit' {
                $btnGo.Text = 'Stop'; $btnGo.BackColor = $C.Btn
                $lblPct.Text = '61.8%   paused: MEGA limit'; Set-Bar 0.618 $C.Warn
                $lblStats.Text = '84.90 GB of 137.40 GB'
                $lblFile.Text = 'Now: big-file.7z   (2 of 3 files done)'
                Set-Help 'MEGA download limit reached' 'Open Proton VPN and click Change server. It continues by itself. Or just wait.' $C.Warn 'Open Proton VPN' {} 'New WARP IP' {} 'Open folder' {}
            }
            'done' {
                $lblPct.Text = 'Download finished'; Set-Bar 1 $C.Ok
                $lblStats.Text = '137.40 GB downloaded'; $lblFile.Text = ''
                Set-Help 'Download finished' 'Everything is in your folder.' $C.Ok 'Open folder' {} $null $null $null $null
            }
            'setup' { $btnGo.Enabled = $false; Set-Help 'One-time setup: install kiwi-dl' 'kiwi-dl does the actual MEGA download. Click Install, wait until it says Done, then Check again.' $C.Warn 'Install kiwi-dl' {} 'Check again' {} $null $null }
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

[void]$form.ShowDialog()
