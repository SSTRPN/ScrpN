# ==============================================================================
# ScrpN v3.5.1 — Smart Composer, Theme Studio & System Tray Suite
# Author / Owner : SSTRPN
# Based on       : scrcpy (https://github.com/Genymobile/scrcpy)
#                  Copyright (C) Genymobile / Romain Vimont (Apache-2.0 License)
# Notice         : All rights to the ScrpN GUI, Smart Composer, presets, theme
#                  engine, tray integration, and workflow automation belong to
#                  SSTRPN. Underlying mirroring and ADB transport are powered by
#                  open-source scrcpy.
# ==============================================================================

param(
    [switch]$StartMinimized
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# --- Loading screen + timing ---
$script:sw = [Diagnostics.Stopwatch]::StartNew()
$script:splash = $null
if (-not $StartMinimized) {
    $script:splash = New-Object System.Windows.Forms.Form -Property @{ FormBorderStyle = "None"; StartPosition = "CenterScreen"; ShowInTaskbar = $false; Size = "320,120"; BackColor = [System.Drawing.Color]::FromArgb(16,18,24) }
    $script:splash.Controls.Add((New-Object System.Windows.Forms.Label -Property @{ Text = "ScrpN  •  Loading..."; Dock = "Fill"; TextAlign = "MiddleCenter"; ForeColor = [System.Drawing.Color]::White; Font = New-Object System.Drawing.Font("Segoe UI", 14) }))
    $script:splash.Show(); $script:splash.Refresh()
}

# --- Dynamic Self-Contained Paths (Runs from ANY folder) ---
$script:appDir = if ($PSScriptRoot) { $PSScriptRoot } else {
    $cmdPath = [Environment]::GetCommandLineArgs() | Select-Object -First 1
    if ($cmdPath -and (Test-Path -LiteralPath $cmdPath)) {
        Split-Path -Parent $cmdPath
    } elseif ($MyInvocation.MyCommand.Path) {
        Split-Path -Parent $MyInvocation.MyCommand.Path
    } else {
        (Get-Location).Path
    }
}
if (-not $script:appDir) { $script:appDir = (Get-Location).Path }

$script:isCompiledExe = $false
try {
    $exeArg = [Environment]::GetCommandLineArgs() | Select-Object -First 1
    if ($exeArg -and ($exeArg -imatch "\.exe$") -and (Split-Path -Leaf $exeArg) -ine "powershell.exe") {
        $script:isCompiledExe = $true
    }
} catch {}

$script:startMinArg = [bool]$StartMinimized
try {
    if ([Environment]::GetCommandLineArgs() -contains "-StartMinimized") {
        $script:startMinArg = $true
    }
} catch {}

function Resolve-Tool([string]$exeName) {
    $local = Join-Path $script:appDir $exeName
    if (Test-Path -LiteralPath $local) { return $local }
    $fallback = Join-Path "D:\apps\scrcpy" $exeName
    if (Test-Path -LiteralPath $fallback) { return $fallback }
    $cmd = Get-Command $exeName -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $local
}

function Resolve-LogoIconPath {
    $localIco = Join-Path $script:appDir "scrpn.ico"
    if (Test-Path -LiteralPath $localIco) { return $localIco }
    $fallbackIco = "D:\apps\scrcpy\scrpn.ico"
    if (Test-Path -LiteralPath $fallbackIco) { return $fallbackIco }
    $any = Get-ChildItem -Path $script:appDir -Filter *.ico -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($any) { return $any.FullName }
    return $null
}

$script:scrcpyExe      = Resolve-Tool "scrcpy.exe"
$script:adbExe         = Resolve-Tool "adb.exe"
$script:profilesFile   = Join-Path $script:appDir "_scrcpy_profiles.json"
$script:configFile     = Join-Path $script:appDir "_scrpn_config.json"
foreach ($n in "scrpn_config.json","scrcpy_profiles.json") {
    $old = Join-Path $script:appDir "!$n"; $new = Join-Path $script:appDir "_$n"
    if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath $new)) { Move-Item -LiteralPath $old -Destination $new }
}
$script:activeProcs    = New-Object System.Collections.ArrayList
$script:loadedProfiles = @()
$script:isExiting      = $false
$script:trayNotified   = $false

# --- Theme Engine & Rich Palettes ---
$script:themedButtons  = New-Object System.Collections.ArrayList
$script:themedInputs   = New-Object System.Collections.ArrayList
$script:themedAccents  = New-Object System.Collections.ArrayList

$script:themes = [ordered]@{
    "Cyan Night"     = "#38bdf8"
    "Emerald Forest" = "#10b981"
    "Royal Purple"   = "#a855f7"
    "Crimson Pulse"  = "#f43f5e"
    "Amber Gold"     = "#f59e0b"
    "Earth Olive"    = "#a2c865"
    "Electric Blue"  = "#3b82f6"
    "Copper Clay"    = "#c19a68"
}

$clrBg    = [System.Drawing.Color]::FromArgb(16, 18, 24)
$clrPanel = [System.Drawing.Color]::FromArgb(24, 27, 36)
$clrCard  = [System.Drawing.Color]::FromArgb(34, 38, 49)
$clrInput = [System.Drawing.Color]::FromArgb(14, 16, 22)
$clrGreen = [System.Drawing.Color]::FromArgb(34, 197, 94)
$clrRed   = [System.Drawing.Color]::FromArgb(239, 68, 68)
$clrAmber = [System.Drawing.Color]::FromArgb(245, 158, 11)
$clrText  = [System.Drawing.Color]::FromArgb(241, 245, 249)
$clrMuted = [System.Drawing.Color]::FromArgb(148, 163, 184)
$script:clrAccent = [System.Drawing.Color]::FromArgb(56, 189, 248)

$fontMain  = New-Object System.Drawing.Font("Segoe UI", 9.5)
$fontBold  = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fontBig   = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Bold)
$fontTitle = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
$fontSmall = New-Object System.Drawing.Font("Segoe UI", 8.5)
$fontMono  = New-Object System.Drawing.Font("Consolas", 9)

# --- Config & Profile Persistence ---
function Load-Config {
    $default = [PSCustomObject]@{
        lastWifiIp        = "192.168.1.100:5555"
        autoConnect       = $false
        recordFolder      = [Environment]::GetFolderPath("Desktop")
        accentHex         = "#38bdf8"
        minimizeToTray    = $true
        closeToTray       = $false
        startMinimized    = $false
        autoLaunchStartup = $false
        startupProfile    = ""
        language          = "en"
        bgHex             = "#101218"
        showWelcome       = $true
    }
    if (-not (Test-Path -LiteralPath $script:configFile)) { return $default }
    try {
        $raw = Get-Content -Path $script:configFile -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $default }
        $parsed = $raw | ConvertFrom-Json
        if (-not $parsed.lastWifiIp)            { $parsed | Add-Member -NotePropertyName lastWifiIp -NotePropertyValue $default.lastWifiIp -Force }
        if ($null -eq $parsed.autoConnect)      { $parsed | Add-Member -NotePropertyName autoConnect -NotePropertyValue $false -Force }
        if (-not $parsed.recordFolder)          { $parsed | Add-Member -NotePropertyName recordFolder -NotePropertyValue $default.recordFolder -Force }
        if (-not $parsed.accentHex)             { $parsed | Add-Member -NotePropertyName accentHex -NotePropertyValue $default.accentHex -Force }
        if ($null -eq $parsed.minimizeToTray)   { $parsed | Add-Member -NotePropertyName minimizeToTray -NotePropertyValue $true -Force }
        if ($null -eq $parsed.closeToTray)      { $parsed | Add-Member -NotePropertyName closeToTray -NotePropertyValue $false -Force }
        if ($null -eq $parsed.startMinimized)   { $parsed | Add-Member -NotePropertyName startMinimized -NotePropertyValue $false -Force }
        if ($null -eq $parsed.autoLaunchStartup){ $parsed | Add-Member -NotePropertyName autoLaunchStartup -NotePropertyValue $false -Force }
        if ($null -eq $parsed.startupProfile)   { $parsed | Add-Member -NotePropertyName startupProfile -NotePropertyValue "" -Force }
        foreach ($kv in @{language="en"; bgHex="#101218"; showWelcome=$true}.GetEnumerator()) {
            if ($null -eq $parsed.($kv.Key)) { $parsed | Add-Member $kv.Key $kv.Value -Force }
        }
        return $parsed
    } catch { return $default }
}

function Save-Config($cfg) {
    try { $cfg | ConvertTo-Json -Depth 4 | Set-Content -Path $script:configFile -Encoding UTF8 } catch {}
}

$script:appConfig = Load-Config

function Parse-HexColor([string]$hex) {
    try {
        $h = $hex.Trim()
        if (-not $h.StartsWith("#")) { $h = "#$h" }
        if ($h -match "^#[0-9A-Fa-f]{6}$") {
            return [System.Drawing.ColorTranslator]::FromHtml($h)
        }
    } catch {}
    return $null
}

function New-TrayIcon([System.Drawing.Color]$accentColor) {
    $icoPath = Resolve-LogoIconPath
    if ($icoPath) {
        try {
            return (New-Object System.Drawing.Icon($icoPath))
        } catch {}
    }
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(20, 24, 34))
    $pen = New-Object System.Drawing.Pen($accentColor, 2.5)
    $g.FillEllipse($bgBrush, 2, 2, 28, 28)
    $g.DrawEllipse($pen, 2, 2, 28, 28)
    $fontIco = New-Object System.Drawing.Font("Segoe UI", 13, [System.Drawing.FontStyle]::Bold)
    $txtBrush = New-Object System.Drawing.SolidBrush($accentColor)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $g.DrawString("S", $fontIco, $txtBrush, (New-Object System.Drawing.RectangleF(0, 1, 32, 32)), $sf)
    $hIcon = $bmp.GetHicon()
    $icon = [System.Drawing.Icon]::FromHandle($hIcon)
    $g.Dispose(); $bgBrush.Dispose(); $pen.Dispose(); $fontIco.Dispose(); $txtBrush.Dispose(); $sf.Dispose()
    return $icon
}

function Apply-AccentColor([string]$hex, [bool]$save = $true) {
    $col = Parse-HexColor $hex
    if (-not $col) { return $false }
    $script:clrAccent = $col
    foreach ($lbl in $script:themedAccents) {
        if ($lbl -and -not $lbl.IsDisposed) { $lbl.ForeColor = $col }
    }
    foreach ($btn in $script:themedButtons) {
        if ($btn -and -not $btn.IsDisposed) {
            if ($btn.Tag -eq "ACCENT_FILL") {
                $r = [Math]::Max(0, [int]($col.R * 0.55))
                $g = [Math]::Max(0, [int]($col.G * 0.55))
                $b = [Math]::Max(0, [int]($col.B * 0.55))
                $btn.BackColor = [System.Drawing.Color]::FromArgb($r, $g, $b)
                $btn.FlatAppearance.BorderColor = $col
            } else {
                $btn.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(60, 70, 88)
            }
        }
    }
    if ($pnlHueSwatch -and -not $pnlHueSwatch.IsDisposed) {
        $pnlHueSwatch.BackColor = $col
    }
    if ($txtHexCode -and -not $txtHexCode.IsDisposed -and $txtHexCode.Text.Trim().ToLower() -ne $hex.Trim().ToLower()) {
        $txtHexCode.Text = $hex.Trim().ToUpper()
    }
    if ($script:trayIcon) {
        $script:trayIcon.Icon = New-TrayIcon $col
    }
    if ($script:nav) { Update-Nav }
    if ($save) {
        $script:appConfig.accentHex = $hex.Trim().ToUpper()
        Save-Config $script:appConfig
    }
    return $true
}

function Get-StartupShortcutPath {
    $startupDir = [Environment]::GetFolderPath("Startup")
    return (Join-Path $startupDir "_ScrpN.lnk")
}

function Set-StartupShortcut([bool]$enable) {
    $lnkPath = Get-StartupShortcutPath
    if (-not $enable) {
        if (Test-Path -LiteralPath $lnkPath) { Remove-Item -Path $lnkPath -Force -ErrorAction SilentlyContinue }
        return $true
    }
    try {
        $exePath    = Join-Path $script:appDir "_ScrpN.exe"
        $scriptPath = $PSCommandPath
        $icoPath    = Resolve-LogoIconPath
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        if ($script:isCompiledExe -or (Test-Path -LiteralPath $exePath)) {
            $sc.TargetPath = $exePath
            $sc.Arguments  = "-StartMinimized"
        } else {
            $sc.TargetPath = "powershell.exe"
            $sc.Arguments  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$scriptPath`" -StartMinimized"
        }
        $sc.WorkingDirectory = $script:appDir
        $sc.Description = "ScrpN v3.5.1 — Launch minimized to system tray"
        if ($icoPath) {
            $sc.IconLocation = "$icoPath,0"
        }
        $sc.Save()
        [System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) | Out-Null
        return $true
    } catch {
        Log-Msg "Startup shortcut error: $($_.Exception.Message)" "ERR"
        return $false
    }
}

function Get-SelectedSerial {
    $sel = $cmbDevices.SelectedItem
    if ($sel -and $sel -ne "(Auto)") { return ($sel -split "\s+")[0] }
    return $null
}

function Export-ScrcpyCommand([string[]]$argsList) {
    $prefix = @()
    $s = Get-SelectedSerial
    if ($s) { $prefix += @("-s", $s) }
    $all = @($prefix + $argsList)
    $quoted = ($all | ForEach-Object { if ($_ -match "\s") { "`"$_`"" } else { $_ } }) -join " "
    $full = "`"$($script:scrcpyExe)`" $quoted"
    [System.Windows.Forms.Clipboard]::SetText($full)
    Log-Msg "Copied command: $full" "OK"
    [System.Windows.Forms.MessageBox]::Show("Copied to clipboard:`n`n$full", "ScrpN", "OK", "Information") | Out-Null
}

function Open-RecordFolder {
    $dir = $script:appConfig.recordFolder
    if (-not (Test-Path -LiteralPath $dir)) { $dir = [Environment]::GetFolderPath("Desktop") }
    Start-Process "explorer.exe" -ArgumentList "`"$dir`""
    Log-Msg "Opened output folder: $dir" "INFO"
}

function Export-ActivityLog {
    $sfd = New-Object System.Windows.Forms.SaveFileDialog
    $sfd.Filter = "Log File (*.log)|*.log|Text File (*.txt)|*.txt"
    $sfd.FileName = "_scrpn_log_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
    if ($sfd.ShowDialog() -eq "OK") {
        $txtLog.Text | Set-Content -Path $sfd.FileName -Encoding UTF8
        Log-Msg "Exported log to $($sfd.FileName)" "OK"
    }
}

function Run-AdbDiag([string]$title, [string[]]$adbArgs) {
    if (-not (Test-Path -LiteralPath $script:adbExe)) {
        Log-Msg "adb.exe not found at $($script:adbExe)" "ERR"
        return
    }
    Start-Tool $script:adbExe $adbArgs {
        param($out, $title)
        $dlg = New-Object System.Windows.Forms.Form
        $dlg.Text = "ScrpN — $title"; $dlg.Size = New-Object System.Drawing.Size(760, 440)
        $dlg.StartPosition = "CenterScreen"
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = "Both"; $tb.Dock = "Fill"
        Style-Input $tb; $tb.Font = $fontMono; $tb.Text = $out -replace "\r?\n", "`r`n"
        $dlg.Controls.Add($tb); $dlg.Show()
    } $title
}

function Launch-StartupProfileIfConfigured {
    if (-not $script:appConfig.autoLaunchStartup) { return }
    $targetName = $script:appConfig.startupProfile
    if ([string]::IsNullOrWhiteSpace($targetName)) { return }
    $match = @(Load-Profiles) | Where-Object { $_.name -eq $targetName } | Select-Object -First 1
    if ($match) {
        Log-Msg "Auto-launching startup profile '$($match.name)'..." "RUN"
        Start-ScrcpyProcess $match.name @($match.args)
    }
}

function Load-Profiles {
    if (-not (Test-Path -LiteralPath $script:profilesFile)) { return @() }
    try {
        $raw = Get-Content -Path $script:profilesFile -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
        $parsed = $raw | ConvertFrom-Json
        if ($parsed -is [System.Array]) { return $parsed }
        return @($parsed)
    } catch { return @() }
}

function Save-ProfilesList($list) {
    try {
        $list | ConvertTo-Json -Depth 4 | Set-Content -Path $script:profilesFile -Encoding UTF8
    } catch {
        Log-Msg "Could not save profiles: $($_.Exception.Message)" "ERR"
    }
}

# --- Logging & UI Helpers ---
function Log-Msg([string]$msg, [string]$level = "INFO") {
    $ts = Get-Date -Format "HH:mm:ss"
    $line = "[$ts] [$level] $msg`r`n"
    if ($txtLog -and -not $txtLog.IsDisposed) {
        $txtLog.AppendText($line)
        $txtLog.SelectionStart = $txtLog.Text.Length
        $txtLog.ScrollToCaret()
    }
}

function New-DarkButton([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, $bg = $null, [bool]$isAccent = $false) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = "Flat"
    $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(60, 70, 88)
    $b.FlatAppearance.BorderSize = 1
    $b.BackColor = if ($bg) { $bg } else { $clrCard }
    $b.ForeColor = $clrText
    $b.Font = $fontBold
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    if ($isAccent) { $b.Tag = "ACCENT_FILL" }
    [void]$script:themedButtons.Add($b)
    return $b
}

function New-Label([string]$text, [int]$x, [int]$y, [int]$w = 200, [int]$h = 20, $color = $null, $font = $null, [bool]$isAccent = $false) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text
    $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.Size = New-Object System.Drawing.Size($w, $h)
    $l.ForeColor = if ($color) { $color } else { $clrText }
    $l.Font = if ($font) { $font } else { $fontMain }
    if ($isAccent) { [void]$script:themedAccents.Add($l) }
    return $l
}

function New-Check([string]$text, [int]$x, [int]$y, [int]$w = 200, [bool]$checked = $false, $font = $null) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text
    $c.Location = New-Object System.Drawing.Point($x, $y)
    $c.Size = New-Object System.Drawing.Size($w, 24)
    $c.ForeColor = $clrText
    $c.Font = if ($font) { $font } else { $fontMain }
    $c.Checked = $checked
    return $c
}

function Style-Input($ctrl) {
    $ctrl.BackColor = $clrInput
    $ctrl.ForeColor = $clrText
    $ctrl.Font = $fontMain
    [void]$script:themedInputs.Add($ctrl)
}

# --- Core Process Engine ---
$script:jobs = New-Object System.Collections.ArrayList
$jobTimer = New-Object System.Windows.Forms.Timer
$jobTimer.Interval = 80
$jobTimer.Add_Tick({
    foreach ($j in @($script:jobs)) {
        if (-not $j.P.HasExited) { continue }
        if ($j.O -and -not ($j.O.IsCompleted -and $j.E.IsCompleted)) { continue }
        $script:jobs.Remove($j)
        $text = if ($j.O) { ($j.O.Result + $j.E.Result).Trim() } else { "" }
        if ($j.Done) { try { & $j.Done $text $j.State } catch { Log-Msg $_.Exception.Message "ERR" } }
    }
    if ($script:jobs.Count -eq 0) { $jobTimer.Stop() }
})

function Join-Args([string[]]$argv) { ($argv | ForEach-Object { if ($_ -match "\s") { "`"$_`"" } else { $_ } }) -join " " }

# Runs a tool without freezing the window. -NoCapture is for start-server (its daemon holds pipes open).
function Start-Tool([string]$exe, [string[]]$argv, [scriptblock]$done, $state, [switch]$NoCapture) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo($exe, (Join-Args $argv))
        $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = -not $NoCapture; $psi.RedirectStandardError = -not $NoCapture
        $p = [System.Diagnostics.Process]::Start($psi)
        $j = @{ P = $p; O = $null; E = $null; Done = $done; State = $state }
        if (-not $NoCapture) { $j.O = $p.StandardOutput.ReadToEndAsync(); $j.E = $p.StandardError.ReadToEndAsync() }
        [void]$script:jobs.Add($j); $jobTimer.Start()
    } catch { Log-Msg "Cannot run $exe : $($_.Exception.Message)" "ERR" }
}

function Start-Adb([string[]]$argv, [scriptblock]$done, $state) {
    $s = Get-SelectedSerial
    if ($s) { $argv = @("-s", $s) + $argv }
    if (-not $done) { $done = { param($t) Log-Msg $(if ($t) { $t } else { "Done." }) "ADB" } }
    Start-Tool $script:adbExe $argv $done $state
}

function Update-ProcessStatus {
    $alive = @()
    foreach ($p in $script:activeProcs) {
        if ($p.HasExited -and $p.ExitCode -ne 0 -and $p.ErrTask -and $p.ErrTask.IsCompleted) {
            Log-Msg "scrcpy failed: $($p.ErrTask.Result.Trim())" "ERR"
        }
    }
    foreach ($p in $script:activeProcs) {
        if ($p -and -not $p.HasExited) { $alive += $p }
    }
    $script:activeProcs.Clear()
    foreach ($p in $alive) { [void]$script:activeProcs.Add($p) }
    if ($lblStatus -and -not $lblStatus.IsDisposed) {
        if ($alive.Count -gt 0) {
            $lblStatus.Text = "$(T 'Active'): $($alive.Count)"
            $lblStatus.ForeColor = $clrGreen
            $btnStopAll.Enabled = $true
        } else {
            $lblStatus.Text = T "Idle"
            $lblStatus.ForeColor = $clrMuted
            $btnStopAll.Enabled = $false
        }
    }
    if ($script:trayIcon) {
        $script:trayIcon.Text = if ($alive.Count -gt 0) { "ScrpN v3.5.1 — $($alive.Count) active stream(s)" } else { "ScrpN v3.5.1 — Idle" }
    }
}

function Stop-AllScrcpy {
    foreach ($p in @($script:activeProcs)) {
        if ($p -and -not $p.HasExited) {
            try { if (-not ($p.CloseMainWindow() -and $p.WaitForExit(2000))) { $p.Kill() } } catch {}
        }
    }
    $script:activeProcs.Clear()
    Update-ProcessStatus
    Log-Msg "All active scrcpy sessions stopped." "OK"
}

function Start-ScrcpyProcess([string]$label, [string[]]$argsList) {
    if (-not (Test-Path -LiteralPath $script:scrcpyExe)) {
        [System.Windows.Forms.MessageBox]::Show(
            "scrcpy.exe was not found.`nPlace ScrpN inside your scrcpy folder or ensure scrcpy.exe is in PATH.`n`nChecked: $($script:scrcpyExe)",
            "ScrpN — Missing scrcpy.exe", "OK", "Error") | Out-Null
        return
    }
    $finalArgs = @()
    $isOtg = ($argsList -contains "--otg")
    if (-not $isOtg) {
        $sel = $cmbDevices.SelectedItem
        if ($sel -and $sel -ne "(Auto)") {
            $cleanSerial = ($sel -split "\s+")[0]
            $finalArgs += @("-s", $cleanSerial)
        }
    }
    $finalArgs += $argsList

    try {
        $argStr = ($finalArgs | ForEach-Object { if ($_ -match "\s") { "`"$_`"" } else { $_ } }) -join " "
        Log-Msg "Launching '$label': scrcpy $argStr" "RUN"
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $script:scrcpyExe
        $psi.Arguments = $argStr
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardError = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        $proc | Add-Member -NotePropertyName ErrTask -NotePropertyValue $proc.StandardError.ReadToEndAsync()
        [void]$script:activeProcs.Add($proc)
        Update-ProcessStatus
    } catch {
        Log-Msg "Launch error: $($_.Exception.Message)" "ERR"
    }
}

$script:tSetup = $script:sw.Elapsed.TotalSeconds

# ==============================================================================
# MAIN WINDOW
# ==============================================================================
$form = New-Object System.Windows.Forms.Form
$form.Text = "ScrpN v3.5.1  —  by SSTRPN (Based on scrcpy)"
$form.Size = New-Object System.Drawing.Size(980, 740)
$form.MinimumSize = New-Object System.Drawing.Size(940, 700)
$form.StartPosition = "CenterScreen"
$form.BackColor = $clrBg
$form.ForeColor = $clrText
$form.Font = $fontMain

$logoIcoPath = Resolve-LogoIconPath
if ($logoIcoPath) {
    try { $form.Icon = New-Object System.Drawing.Icon($logoIcoPath) } catch {}
}

# --- Header Bar ---
$pnlHeader = New-Object System.Windows.Forms.Panel
$pnlHeader.Dock = "Top"
$pnlHeader.Height = 72
$pnlHeader.BackColor = $clrPanel
$form.Controls.Add($pnlHeader)

$lblTitle = New-Label "ScrpN" 18 10 220 28 $script:clrAccent $fontTitle $true
$lblSub   = New-Label "v3.5.1  •  by SSTRPN  •  Powered by scrcpy" 20 40 310 18 $clrMuted $fontSmall
$pnlHeader.Controls.AddRange(@($lblTitle, $lblSub))

$lblDev = New-Label "Device:" 345 26 52 20 $clrMuted
$cmbDevices = New-Object System.Windows.Forms.ComboBox
$cmbDevices.Location = New-Object System.Drawing.Point(400, 23)
$cmbDevices.Size = New-Object System.Drawing.Size(195, 24)
$cmbDevices.DropDownStyle = "DropDownList"
Style-Input $cmbDevices

$btnRefresh = New-DarkButton "Refresh" 602 21 68 28
$btnTrayMin = New-DarkButton "Hide" 676 21 56 28
$btnStopAll = New-DarkButton "Stop All" 738 21 76 28 ([System.Drawing.Color]::FromArgb(127, 29, 29))
$btnStopAll.Enabled = $false
$lblStatus = New-Label "Idle" 822 26 130 20 $clrMuted $fontBold

$pnlHeader.Controls.AddRange(@($lblDev, $cmbDevices, $btnRefresh, $btnTrayMin, $btnStopAll, $lblStatus))

# --- Footer Ownership Bar ---
$pnlFooter = New-Object System.Windows.Forms.Panel
$pnlFooter.Dock = "Bottom"
$pnlFooter.Height = 26
$pnlFooter.BackColor = $clrPanel
$form.Controls.Add($pnlFooter)
$lblCopy = New-Label "© 2026 SSTRPN — ScrpN. Project belongs to SSTRPN. Based on open-source scrcpy (Genymobile / Apache-2.0)." 14 5 940 18 $clrMuted $fontSmall
$pnlFooter.Controls.Add($lblCopy)

# --- Tab Control ---
$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(14, 82)
$tabs.Size = New-Object System.Drawing.Size(936, 460)
$tabs.Font = $fontBold
$form.Controls.Add($tabs)

function New-Tab([string]$title) {
    $t = New-Object System.Windows.Forms.TabPage
    $t.Text = $title
    $t.BackColor = $clrPanel
    $t.ForeColor = $clrText
    return $t
}

$tabComposer = New-Tab " Smart Composer "
$tabQuick    = New-Tab " Quick Presets "
$tabBuilder  = New-Tab " Pro Builder "
$tabCamera   = New-Tab " Camera & Record "
$tabWireless = New-Tab " Wireless & ADB "
$tabProfiles = New-Tab " Profiles "
$tabTheme    = New-Tab " Appearance "
$tabTools    = New-Tab " Tools & Diag "
$tabs.TabPages.AddRange(@($tabQuick, $tabComposer, $tabCamera, $tabWireless, $tabProfiles, $tabBuilder, $tabTools, $tabTheme))

# ================= TAB 1: SMART COMPOSER =================
$tabComposer.Controls.Add((New-Label "Pick what you need — ScrpN automatically builds & launches the exact stream(s)" 22 14 780 24 $script:clrAccent $fontBig $true))

$tabComposer.Controls.Add((New-Label "1. Streams" 22 48 180 20 $clrAmber $fontBold))
$cVideo  = New-Check "Video (Mirror Screen)"     22 76  210 $true  $fontBig
$cAudio  = New-Check "Phone Audio (to PC)"       22 106 210 $true  $fontBig
$cMic    = New-Check "Phone Mic (Voice Stream)"  22 136 210 $false $fontBig
$cRecord = New-Check "Record to MP4"             22 166 210 $false $fontBig

$tabComposer.Controls.Add((New-Label "2. Screen & Control" 256 48 200 20 $clrAmber $fontBold))
$cScreenOff = New-Check "Turn Phone Screen OFF"   256 76  220 $false $fontBig
$cAwake     = New-Check "Keep Phone Awake"        256 106 220 $true  $fontBig
$cOnTop     = New-Check "Window Always on Top"    256 136 220 $false $fontBig
$cNoCtrl    = New-Check "Read-Only (No Control)"  256 166 220 $false $fontBig

$tabComposer.Controls.Add((New-Label "3. Power Extras" 506 48 200 20 $clrAmber $fontBold))
$cFull   = New-Check "Fullscreen Window"          506 76  215 $false $fontBig
$cBorder = New-Check "Borderless Window"          506 106 215 $false $fontBig
$cGame   = New-Check "Game Mode (120fps/H.265)"   506 136 235 $false $fontBig
$cPad    = New-Check "Gamepad (UHID)"             506 166 215 $false $fontBig

$tabComposer.Controls.Add((New-Label "4. One-Click Common" 750 48 170 20 $clrAmber $fontBold))
$btnC_Norm  = New-DarkButton "Screen + Audio" 750 76  160 32
$btnC_Aud   = New-DarkButton "Audio Only"     750 114 160 32
$btnC_Mic   = New-DarkButton "Mic Only"       750 152 160 32
$btnC_Mixer = New-DarkButton "Volume Mixer"   750 190 160 32

$tabComposer.Controls.AddRange(@(
    $cVideo,$cAudio,$cMic,$cRecord,
    $cScreenOff,$cAwake,$cOnTop,$cNoCtrl,
    $cFull,$cBorder,$cGame,$cPad,
    $btnC_Norm,$btnC_Aud,$btnC_Mic,$btnC_Mixer
))

$tabComposer.Controls.Add((New-Label "Smart Execution Plan (Auto-Generated):" 22 212 360 20 $clrMuted $fontBold))
$txtComposerPlan = New-Object System.Windows.Forms.TextBox
$txtComposerPlan.Location = New-Object System.Drawing.Point(22, 236)
$txtComposerPlan.Size = New-Object System.Drawing.Size(888, 92)
$txtComposerPlan.Multiline = $true; $txtComposerPlan.ReadOnly = $true; $txtComposerPlan.Font = $fontMono
Style-Input $txtComposerPlan
$tabComposer.Controls.Add($txtComposerPlan)

$btnComposeLaunch = New-DarkButton "LAUNCH MY SELECTION" 22 342 430 56 $null $true
$btnComposeLaunch.Font = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
$btnComposeSave  = New-DarkButton "Save Selection as Profile" 468 342 260 56
$btnComposeClear = New-DarkButton "Reset Checks" 744 342 166 56
$tabComposer.Controls.AddRange(@($btnComposeLaunch, $btnComposeSave, $btnComposeClear))

function Build-ComposerStreams {
    $streams = @()
    $vid=$cVideo.Checked; $aud=$cAudio.Checked; $mic=$cMic.Checked; $rec=$cRecord.Checked
    $sOff=$cScreenOff.Checked; $awake=$cAwake.Checked; $onTop=$cOnTop.Checked; $noCtl=$cNoCtrl.Checked
    $full=$cFull.Checked; $bord=$cBorder.Checked; $game=$cGame.Checked; $pad=$cPad.Checked

    if ($vid -or $aud -or $rec -or $sOff) {
        $a = @()
        if (-not $vid) { $a += @("--no-video", "--no-window") }
        if (-not $aud -and -not ($mic -and -not $vid)) { $a += "--no-audio" }
        if ($noCtl -or (-not $vid -and -not $sOff)) { $a += "--no-control" }
        if ($sOff)  { $a += "--turn-screen-off" }
        if ($awake) { $a += "--stay-awake" }
        if ($vid -and $onTop) { $a += "--always-on-top" }
        if ($vid -and $full)  { $a += "--fullscreen" }
        if ($vid -and $bord)  { $a += "--window-borderless" }
        if ($vid -and $game)  { $a += @("--max-fps=120", "--video-bit-rate=12M", "--video-codec=h265") }
        if ($pad)   { $a += "--gamepad=uhid" }
        if ($a -contains "--no-control") { $a = @($a | Where-Object { $_ -notin "--stay-awake","--turn-screen-off" }) }
        if ($rec) {
            $ts = Get-Date -Format "yyyyMMdd_HHmmss"
            $outFile = Join-Path $script:appConfig.recordFolder "_scrpn_$ts.mkv"
            $a += "--record=$outFile"
        }
        if ($mic -and (-not $aud)) {
            $a = @($a | Where-Object { $_ -ne "--no-audio" })
            $a += "--audio-source=mic"
            $streams += [PSCustomObject]@{ Label="Main + Mic Stream"; Args=$a }
            return $streams
        }
        $lbl = if ($vid -and $aud) { "Screen + Audio" } elseif ($vid) { "Screen Only" } elseif ($aud) { "Phone Audio Only" } else { "Screen Control" }
        $streams += [PSCustomObject]@{ Label=$lbl; Args=$a }
    }
    if ($mic) {
        $streams += [PSCustomObject]@{
            Label = "Phone Mic Stream"
            Args  = @("--no-video", "--no-control", "--no-window", "--audio-source=mic")
        }
    }
    return $streams
}

$refreshComposerPlan = {
    $plan = @(Build-ComposerStreams)
    if ($plan.Count -eq 0) {
        $txtComposerPlan.Text = "Nothing selected. Check at least one option above (e.g., Video, Audio, Mic, or Screen OFF)."
        return
    }
    $lines = @()
    for ($i = 0; $i -lt $plan.Count; $i++) {
        $p = $plan[$i]
        $lines += "Stream $($i+1) [$($p.Label)]:  scrcpy $($p.Args -join ' ')"
    }
    if ($plan.Count -gt 1) {
        $lines += ""
        $lines += "TIP: Both Phone Audio and Mic will run independently. Route the SECOND 'scrcpy' entry to VB-Cable in Windows Volume Mixer."
    }
    $txtComposerPlan.Text = $lines -join "`r`n"
}

foreach ($chk in @($cVideo,$cAudio,$cMic,$cRecord,$cScreenOff,$cAwake,$cOnTop,$cNoCtrl,$cFull,$cBorder,$cGame,$cPad)) {
    $chk.Add_CheckedChanged($refreshComposerPlan)
}
& $refreshComposerPlan

$btnC_Norm.Add_Click({ $cVideo.Checked=$true; $cAudio.Checked=$true; $cMic.Checked=$false; $cRecord.Checked=$false; $cScreenOff.Checked=$false; $cAwake.Checked=$true; $cOnTop.Checked=$false; $cNoCtrl.Checked=$false })
$btnC_Aud.Add_Click({ $cVideo.Checked=$false; $cAudio.Checked=$true; $cMic.Checked=$false; $cRecord.Checked=$false; $cScreenOff.Checked=$false; $cAwake.Checked=$false; $cOnTop.Checked=$false; $cNoCtrl.Checked=$true })
$btnC_Mic.Add_Click({ $cVideo.Checked=$false; $cAudio.Checked=$false; $cMic.Checked=$true; $cRecord.Checked=$false; $cScreenOff.Checked=$false; $cAwake.Checked=$false; $cOnTop.Checked=$false; $cNoCtrl.Checked=$true })
$btnC_Mixer.Add_Click({ try { Start-Process "ms-settings:apps-volume" } catch { Start-Process "sndvol.exe" } })

$btnComposeLaunch.Add_Click({
    $plan = @(Build-ComposerStreams)
    if ($plan.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("Check at least one option first!", "ScrpN", "OK", "Information") | Out-Null
        return
    }
    foreach ($s in $plan) { Start-ScrcpyProcess $s.Label $s.Args }
})
$btnComposeClear.Add_Click({ foreach ($chk in @($cVideo,$cAudio,$cMic,$cRecord,$cScreenOff,$cAwake,$cOnTop,$cNoCtrl,$cFull,$cBorder,$cGame,$cPad)) { $chk.Checked = $false } })
$btnComposeSave.Add_Click({
    $plan = @(Build-ComposerStreams)
    if ($plan.Count -eq 0) { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $n = [Microsoft.VisualBasic.Interaction]::InputBox("Enter a name for this Smart Composer profile:", "Save Profile", "My Custom Mode")
    if ([string]::IsNullOrWhiteSpace($n)) { return }
    $list = [System.Collections.ArrayList]@(Load-Profiles)
    [void]$list.Add([PSCustomObject]@{ name = $n.Trim(); args = @($plan[0].Args) })
    Save-ProfilesList $list; Refresh-ProfilesGrid
    Log-Msg "Saved profile '$($n.Trim())' to _scrcpy_profiles.json" "OK"
})

# ================= TAB 2: QUICK PRESETS =================
$presets = @(
    @{ T="Screen + Audio`n(Normal Mirroring)";          A=@() },
    @{ T="Audio Only`n(No Window, USB Audio)";          A=@("--no-video","--no-control","--no-window") },
    @{ T="Screen Only`n(No Audio Forwarding)";          A=@("--no-audio") },
    @{ T="Screen OFF + Audio`n(Stay Awake)";            A=@("--turn-screen-off","--stay-awake") },
    @{ T="Always on Top`n+ Audio + Stay Awake";         A=@("--stay-awake","--always-on-top") },
    @{ T="Screen OFF + Top`n+ Audio + Stay Awake";      A=@("--turn-screen-off","--stay-awake","--always-on-top") },
    @{ T="Game Mode`n(120fps / 12M / H.265)";           A=@("--max-fps=120","--video-bit-rate=12M","--video-codec=h265","--stay-awake") },
    @{ T="Virtual Display`n(1920x1080/240 Desktop)";    A=@("--new-display=1920x1080/240","--stay-awake") },
    @{ T="Gamepad + Screen`n(UHID Controller Mode)";    A=@("--gamepad=uhid","--stay-awake") },
    @{ T="OTG Mode`n(No USB Debug / Mouse+KB)";         A=@("--otg") },
    @{ T="Low Latency`n(720p / 4M / 60fps)";            A=@("--max-size=720","--video-bit-rate=4M","--max-fps=60") },
    @{ T="Record Screen + Audio`n(Save MP4)";           A=@("RECORD_NOW") }
)
$col = 0; $row = 0
foreach ($pr in $presets) {
    $x = 22 + ($col * 224); $y = 24 + ($row * 130)
    $btn = New-DarkButton $pr.T $x $y 210 112
    $btn.Tag = $pr
    $btn.Add_Click({
        $tag = $this.Tag
        if ($tag.A.Count -eq 1 -and $tag.A[0] -eq "RECORD_NOW") {
            $ts = Get-Date -Format "yyyyMMdd_HHmmss"
            $outFile = Join-Path $script:appConfig.recordFolder "_scrpn_$ts.mkv"
            Start-ScrcpyProcess "Record Screen + Audio" @("--record=$outFile")
        } else {
            Start-ScrcpyProcess ($tag.T -replace "`n"," ") $tag.A
        }
    })
    $tabQuick.Controls.Add($btn)
    $col++; if ($col -ge 4) { $col = 0; $row++ }
}

# ================= TAB 3: PRO BUILDER =================
$tabBuilder.Controls.Add((New-Label "Video & Display" 22 18 180 20 $script:clrAccent $fontBold $true))
$tabBuilder.Controls.Add((New-Label "Max Size:" 22 46 80 20 $clrMuted))
$cmbMaxSize = New-Object System.Windows.Forms.ComboBox; $cmbMaxSize.Location = New-Object System.Drawing.Point(106, 43); $cmbMaxSize.Size = New-Object System.Drawing.Size(134, 24); $cmbMaxSize.DropDownStyle = "DropDownList"; $cmbMaxSize.Items.AddRange(@("Default","1920","1280","1024","720","0 (Native)")); $cmbMaxSize.SelectedIndex = 0; Style-Input $cmbMaxSize
$tabBuilder.Controls.Add((New-Label "Bitrate:" 22 78 80 20 $clrMuted))
$cmbBitrate = New-Object System.Windows.Forms.ComboBox; $cmbBitrate.Location = New-Object System.Drawing.Point(106, 75); $cmbBitrate.Size = New-Object System.Drawing.Size(134, 24); $cmbBitrate.DropDownStyle = "DropDownList"; $cmbBitrate.Items.AddRange(@("Default","4M","8M","12M","16M","20M","32M")); $cmbBitrate.SelectedIndex = 0; Style-Input $cmbBitrate
$tabBuilder.Controls.Add((New-Label "Max FPS:" 22 110 80 20 $clrMuted))
$cmbFps = New-Object System.Windows.Forms.ComboBox; $cmbFps.Location = New-Object System.Drawing.Point(106, 107); $cmbFps.Size = New-Object System.Drawing.Size(134, 24); $cmbFps.DropDownStyle = "DropDownList"; $cmbFps.Items.AddRange(@("Default","30","60","90","120")); $cmbFps.SelectedIndex = 0; Style-Input $cmbFps
$tabBuilder.Controls.Add((New-Label "Video Codec:" 22 142 80 20 $clrMuted))
$cmbCodec = New-Object System.Windows.Forms.ComboBox; $cmbCodec.Location = New-Object System.Drawing.Point(106, 139); $cmbCodec.Size = New-Object System.Drawing.Size(134, 24); $cmbCodec.DropDownStyle = "DropDownList"; $cmbCodec.Items.AddRange(@("Default","h264","h265","av1")); $cmbCodec.SelectedIndex = 0; Style-Input $cmbCodec
$tabBuilder.Controls.Add((New-Label "Orientation:" 22 174 80 20 $clrMuted))
$cmbOrient = New-Object System.Windows.Forms.ComboBox; $cmbOrient.Location = New-Object System.Drawing.Point(106, 171); $cmbOrient.Size = New-Object System.Drawing.Size(134, 24); $cmbOrient.DropDownStyle = "DropDownList"; $cmbOrient.Items.AddRange(@("Default","0","90","180","270","flip0")); $cmbOrient.SelectedIndex = 0; Style-Input $cmbOrient

$tabBuilder.Controls.Add((New-Label "Audio, Input & Virtual" 274 18 200 20 $script:clrAccent $fontBold $true))
$tabBuilder.Controls.Add((New-Label "Audio Source:" 274 46 92 20 $clrMuted))
$cmbAudSrc = New-Object System.Windows.Forms.ComboBox; $cmbAudSrc.Location = New-Object System.Drawing.Point(370, 43); $cmbAudSrc.Size = New-Object System.Drawing.Size(148, 24); $cmbAudSrc.DropDownStyle = "DropDownList"; $cmbAudSrc.Items.AddRange(@("output","mic","playback","mic-voice-call")); $cmbAudSrc.SelectedIndex = 0; Style-Input $cmbAudSrc
$tabBuilder.Controls.Add((New-Label "Audio Codec:" 274 78 92 20 $clrMuted))
$cmbAudCodec = New-Object System.Windows.Forms.ComboBox; $cmbAudCodec.Location = New-Object System.Drawing.Point(370, 75); $cmbAudCodec.Size = New-Object System.Drawing.Size(148, 24); $cmbAudCodec.DropDownStyle = "DropDownList"; $cmbAudCodec.Items.AddRange(@("Default","opus","aac","flac","raw")); $cmbAudCodec.SelectedIndex = 0; Style-Input $cmbAudCodec
$tabBuilder.Controls.Add((New-Label "Gamepad:" 274 110 92 20 $clrMuted))
$cmbGamepad = New-Object System.Windows.Forms.ComboBox; $cmbGamepad.Location = New-Object System.Drawing.Point(370, 107); $cmbGamepad.Size = New-Object System.Drawing.Size(148, 24); $cmbGamepad.DropDownStyle = "DropDownList"; $cmbGamepad.Items.AddRange(@("disabled","uhid","aoa")); $cmbGamepad.SelectedIndex = 0; Style-Input $cmbGamepad
$tabBuilder.Controls.Add((New-Label "Virtual Display:" 274 142 92 20 $clrMuted))
$txtNewDisplay = New-Object System.Windows.Forms.TextBox; $txtNewDisplay.Location = New-Object System.Drawing.Point(370, 139); $txtNewDisplay.Size = New-Object System.Drawing.Size(148, 24); Style-Input $txtNewDisplay
$tabBuilder.Controls.Add((New-Label "Extra Flags:" 274 174 92 20 $clrMuted))
$txtExtra = New-Object System.Windows.Forms.TextBox; $txtExtra.Location = New-Object System.Drawing.Point(370, 171); $txtExtra.Size = New-Object System.Drawing.Size(148, 24); Style-Input $txtExtra

$tabBuilder.Controls.Add((New-Label "Behavior & Window Toggles" 552 18 260 20 $script:clrAccent $fontBold $true))
$chkTurnOff    = New-Check "Turn screen off"      552 44 175
$chkStayAwake  = New-Check "Stay awake"           552 70 175 $true
$chkOnTop      = New-Check "Always on top"        552 96 175
$chkFullscreen = New-Check "Fullscreen"           552 122 175
$chkBorderless = New-Check "Borderless window"    552 148 175
$chkNoVideo    = New-Check "No video (audio only)"552 174 175
$chkNoAudio    = New-Check "No audio"             736 44 165
$chkNoControl  = New-Check "Read-only (no ctrl)"  736 70 165
$chkShowTouch  = New-Check "Show touches"         736 96 165
$chkHidKb      = New-Check "UHID Keyboard"        736 122 165
$chkHidMouse   = New-Check "UHID Mouse"           736 148 165
$chkPowerOffCl = New-Check "Power off on close"   736 174 165

$tabBuilder.Controls.AddRange(@($cmbMaxSize,$cmbBitrate,$cmbFps,$cmbCodec,$cmbOrient,$cmbAudSrc,$cmbAudCodec,$cmbGamepad,$txtNewDisplay,$txtExtra,$chkTurnOff,$chkStayAwake,$chkOnTop,$chkFullscreen,$chkBorderless,$chkNoVideo,$chkNoAudio,$chkNoControl,$chkShowTouch,$chkHidKb,$chkHidMouse,$chkPowerOffCl))
$tabBuilder.Controls.Add((New-Label "Profile Name:" 22 238 90 20 $clrMuted))
$txtProfName = New-Object System.Windows.Forms.TextBox; $txtProfName.Location = New-Object System.Drawing.Point(116, 235); $txtProfName.Size = New-Object System.Drawing.Size(270, 24); Style-Input $txtProfName
$btnBuildRun  = New-DarkButton "Launch Custom Config" 404 228 235 40 $null $true
$btnBuildSave = New-DarkButton "Save as Profile" 654 228 235 40
$tabBuilder.Controls.AddRange(@($txtProfName, $btnBuildRun, $btnBuildSave))
$tabBuilder.Controls.Add((New-Label "Live Generated Command:" 22 288 240 20 $clrMuted))
$txtCmdPreview = New-Object System.Windows.Forms.TextBox; $txtCmdPreview.Location = New-Object System.Drawing.Point(22, 312); $txtCmdPreview.Size = New-Object System.Drawing.Size(868, 80); $txtCmdPreview.Multiline = $true; $txtCmdPreview.ReadOnly = $true; $txtCmdPreview.Font = $fontMono; Style-Input $txtCmdPreview
$tabBuilder.Controls.Add($txtCmdPreview)

function Get-BuilderArgs {
    $a = @()
    if ($chkNoVideo.Checked)    { $a += "--no-video" }
    if ($chkNoAudio.Checked)    { $a += "--no-audio" }
    if ($chkNoControl.Checked)  { $a += "--no-control" }
    if ($chkTurnOff.Checked)    { $a += "--turn-screen-off" }
    if ($chkStayAwake.Checked)  { $a += "--stay-awake" }
    if ($chkOnTop.Checked)      { $a += "--always-on-top" }
    if ($chkFullscreen.Checked) { $a += "--fullscreen" }
    if ($chkBorderless.Checked) { $a += "--window-borderless" }
    if ($chkShowTouch.Checked)  { $a += "--show-touches" }
    if ($chkHidKb.Checked)      { $a += "--keyboard=uhid" }
    if ($chkHidMouse.Checked)   { $a += "--mouse=uhid" }
    if ($chkPowerOffCl.Checked) { $a += "--power-off-on-close" }
    if ($cmbMaxSize.SelectedIndex -gt 0) { $v = ($cmbMaxSize.SelectedItem -split " ")[0]; if ($v -ne "0") { $a += "--max-size=$v" } }
    if ($cmbBitrate.SelectedIndex -gt 0) { $a += "--video-bit-rate=$($cmbBitrate.SelectedItem)" }
    if ($cmbFps.SelectedIndex -gt 0)     { $a += "--max-fps=$($cmbFps.SelectedItem)" }
    if ($cmbCodec.SelectedIndex -gt 0)   { $a += "--video-codec=$($cmbCodec.SelectedItem)" }
    if ($cmbOrient.SelectedIndex -gt 0)  { $a += "--capture-orientation=$($cmbOrient.SelectedItem)" }
    if ($cmbAudSrc.SelectedItem -and $cmbAudSrc.SelectedItem -ne "output") { $a += "--audio-source=$($cmbAudSrc.SelectedItem)" }
    if ($cmbAudCodec.SelectedIndex -gt 0) { $a += "--audio-codec=$($cmbAudCodec.SelectedItem)" }
    if ($cmbGamepad.SelectedIndex -gt 0)  { $a += "--gamepad=$($cmbGamepad.SelectedItem)" }
    if (-not [string]::IsNullOrWhiteSpace($txtNewDisplay.Text)) { $a += "--new-display=$($txtNewDisplay.Text.Trim())" }
    if (-not [string]::IsNullOrWhiteSpace($txtExtra.Text)) { $matches = [regex]::Matches($txtExtra.Text, '("[^"]*"|\S+)'); foreach ($m in $matches) { $a += $m.Value.Trim('"') } }
    return $a
}

$updatePreview = { $txtCmdPreview.Text = "scrcpy.exe " + ((Get-BuilderArgs) -join " ") }
foreach ($ctrl in @($cmbMaxSize,$cmbBitrate,$cmbFps,$cmbCodec,$cmbOrient,$cmbAudSrc,$cmbAudCodec,$cmbGamepad)) { $ctrl.Add_SelectedIndexChanged($updatePreview) }
foreach ($ctrl in @($chkTurnOff,$chkStayAwake,$chkOnTop,$chkFullscreen,$chkBorderless,$chkNoVideo,$chkNoAudio,$chkNoControl,$chkShowTouch,$chkHidKb,$chkHidMouse,$chkPowerOffCl)) { $ctrl.Add_CheckedChanged($updatePreview) }
foreach ($ctrl in @($txtNewDisplay,$txtExtra)) { $ctrl.Add_TextChanged($updatePreview) }
& $updatePreview

$btnBuildRun.Add_Click({ Start-ScrcpyProcess "Custom Builder" (Get-BuilderArgs) })
$btnBuildSave.Add_Click({
    $n = $txtProfName.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($n)) { [System.Windows.Forms.MessageBox]::Show("Enter a Profile Name first.", "Missing Name", "OK", "Warning") | Out-Null; return }
    $list = [System.Collections.ArrayList]@(Load-Profiles)
    [void]$list.Add([PSCustomObject]@{ name = $n; args = @(Get-BuilderArgs) })
    Save-ProfilesList $list; Refresh-ProfilesGrid; Log-Msg "Saved profile '$n' to _scrcpy_profiles.json" "OK"; $txtProfName.Text = ""
})

# ================= TAB 4: CAMERA & RECORD =================
$tabCamera.Controls.Add((New-Label "Camera / Webcam Mode (Android 12+)" 24 22 500 22 $script:clrAccent $fontBold $true))
$tabCamera.Controls.Add((New-Label "Facing:" 24 56 60 20 $clrMuted))
$cmbCamFacing = New-Object System.Windows.Forms.ComboBox; $cmbCamFacing.Location = New-Object System.Drawing.Point(88, 53); $cmbCamFacing.Size = New-Object System.Drawing.Size(120, 24); $cmbCamFacing.DropDownStyle = "DropDownList"; $cmbCamFacing.Items.AddRange(@("back","front","external")); $cmbCamFacing.SelectedIndex = 0; Style-Input $cmbCamFacing
$tabCamera.Controls.Add((New-Label "Size:" 228 56 50 20 $clrMuted))
$cmbCamSize = New-Object System.Windows.Forms.ComboBox; $cmbCamSize.Location = New-Object System.Drawing.Point(278, 53); $cmbCamSize.Size = New-Object System.Drawing.Size(130, 24); $cmbCamSize.DropDownStyle = "DropDownList"; $cmbCamSize.Items.AddRange(@("1920x1080","1280x720","3840x2160")); $cmbCamSize.SelectedIndex = 0; Style-Input $cmbCamSize
$tabCamera.Controls.Add((New-Label "FPS:" 428 56 40 20 $clrMuted))
$cmbCamFps = New-Object System.Windows.Forms.ComboBox; $cmbCamFps.Location = New-Object System.Drawing.Point(470, 53); $cmbCamFps.Size = New-Object System.Drawing.Size(80, 24); $cmbCamFps.DropDownStyle = "DropDownList"; $cmbCamFps.Items.AddRange(@("30","60")); $cmbCamFps.SelectedIndex = 0; Style-Input $cmbCamFps
$chkCamHighSpeed = New-Check "High-speed mode" 570 55 150
$btnCamStart     = New-DarkButton "Start Camera Preview (with Mic)" 24 96 320 44 $null $true
$btnCamNoAudio   = New-DarkButton "Start Camera Preview (Video Only)" 362 96 320 44
$tabCamera.Controls.AddRange(@($cmbCamFacing,$cmbCamSize,$cmbCamFps,$chkCamHighSpeed,$btnCamStart,$btnCamNoAudio))

$btnCamStart.Add_Click({ $a = @("--video-source=camera","--camera-facing=$($cmbCamFacing.SelectedItem)","--camera-size=$($cmbCamSize.SelectedItem)","--camera-fps=$($cmbCamFps.SelectedItem)","--audio-source=mic"); if ($chkCamHighSpeed.Checked) { $a += "--camera-high-speed" }; Start-ScrcpyProcess "Camera Mode ($($cmbCamFacing.SelectedItem))" $a })
$btnCamNoAudio.Add_Click({ $a = @("--video-source=camera","--camera-facing=$($cmbCamFacing.SelectedItem)","--camera-size=$($cmbCamSize.SelectedItem)","--camera-fps=$($cmbCamFps.SelectedItem)","--no-audio"); if ($chkCamHighSpeed.Checked) { $a += "--camera-high-speed" }; Start-ScrcpyProcess "Camera Mode Video Only" $a })

$tabCamera.Controls.Add((New-Label "Screen & Audio Recording" 24 184 400 22 $script:clrAccent $fontBold $true))
$txtRecPath = New-Object System.Windows.Forms.TextBox; $txtRecPath.Location = New-Object System.Drawing.Point(24, 218); $txtRecPath.Size = New-Object System.Drawing.Size(540, 24); $txtRecPath.Text = Join-Path $script:appConfig.recordFolder "_scrpn_recording.mkv"; Style-Input $txtRecPath
$btnBrowseRec = New-DarkButton "Browse..." 574 216 100 28
$btnRecStart  = New-DarkButton "Record Screen + Audio" 24 260 260 44 ([System.Drawing.Color]::FromArgb(127, 29, 29))
$btnRecBg     = New-DarkButton "Record Headless (No Display)" 300 260 260 44
$tabCamera.Controls.AddRange(@($txtRecPath,$btnBrowseRec,$btnRecStart,$btnRecBg))

$btnBrowseRec.Add_Click({
    $sfd = New-Object System.Windows.Forms.SaveFileDialog; $sfd.Filter = "MP4 Video (*.mp4)|*.mp4|MKV Video (*.mkv)|*.mkv|M4A Audio (*.m4a)|*.m4a"; $sfd.FileName = "_scrpn_$(Get-Date -Format 'yyyyMMdd_HHmmss').mp4"
    if ($sfd.ShowDialog() -eq "OK") { $txtRecPath.Text = $sfd.FileName; $script:appConfig.recordFolder = Split-Path -Parent $sfd.FileName; Save-Config $script:appConfig }
})
$btnRecStart.Add_Click({ Start-ScrcpyProcess "Record Session" @("--record=$($txtRecPath.Text)") })
$btnRecBg.Add_Click({ Start-ScrcpyProcess "Headless Record" @("--no-playback","--no-window","--record=$($txtRecPath.Text)") })

# ================= TAB 5: WIRELESS & ADB =================
$tabWireless.Controls.Add((New-Label "Wireless ADB (Wi-Fi)" 24 22 400 22 $script:clrAccent $fontBold $true))
$btnTcpip = New-DarkButton "1. Enable Wi-Fi mode (USB)" 24 54 290 38
$txtIp = New-Object System.Windows.Forms.TextBox; $txtIp.Location = New-Object System.Drawing.Point(24, 108); $txtIp.Size = New-Object System.Drawing.Size(210, 24); $txtIp.Text = $script:appConfig.lastWifiIp; Style-Input $txtIp
$btnConnect    = New-DarkButton "2. Connect Wi-Fi" 244 105 144 30 $null $true
$btnDisconnect = New-DarkButton "Disconnect All" 398 105 130 30
$chkAutoWifi   = New-Check "Auto-connect this IP on startup" 546 108 260 $script:appConfig.autoConnect
$chkAutoWifi.Add_CheckedChanged({ $script:appConfig.autoConnect = $chkAutoWifi.Checked; $script:appConfig.lastWifiIp = $txtIp.Text.Trim(); Save-Config $script:appConfig })

$tabWireless.Controls.Add((New-Label "Quick ADB Toolbox" 24 166 400 22 $script:clrAccent $fontBold $true))
$btnRestartAdb = New-DarkButton "Restart ADB Server" 24 198 205 38
$btnSendApk    = New-DarkButton "Install APK on Phone..." 460 198 205 38
$btnPushFile   = New-DarkButton "Push File to /Download..." 24 248 205 38
$btnWakePhone  = New-DarkButton "Send Wake / Power Key" 242 248 205 38
$btnScreenshot = New-DarkButton "Save Phone Screenshot" 460 248 205 38
$tabWireless.Controls.AddRange(@($btnTcpip,$txtIp,$btnConnect,$btnDisconnect,$chkAutoWifi,$btnRestartAdb,$btnSendApk,$btnPushFile,$btnWakePhone,$btnScreenshot))

$btnTcpip.Add_Click({
    Start-Adb @("shell","ip","route") {
        param($t)
        if ($t -match "wlan\d.*src (\d+\.\d+\.\d+\.\d+)") { $txtIp.Text = "$($Matches[1]):5555" }
        Start-Adb @("tcpip","5555") { param($r) Log-Msg "$r  Now unplug USB and click Connect." "ADB" }
    }
})
$btnConnect.Add_Click({
    $script:appConfig.lastWifiIp = $txtIp.Text.Trim(); Save-Config $script:appConfig
    Start-Tool $script:adbExe @("connect", $script:appConfig.lastWifiIp) { param($t) Log-Msg $t "ADB"; Refresh-Devices }
})
$btnDisconnect.Add_Click({ Start-Tool $script:adbExe @("disconnect") { param($t) Log-Msg $t "ADB"; Refresh-Devices } })
$btnRestartAdb.Add_Click({
    Start-Tool $script:adbExe @("kill-server") { Start-Tool $script:adbExe @("start-server") { Log-Msg "ADB server restarted." "OK"; Refresh-Devices } $null -NoCapture }
})
$btnSendApk.Add_Click({ $ofd = New-Object System.Windows.Forms.OpenFileDialog; $ofd.Filter = "APK Files (*.apk)|*.apk"; if ($ofd.ShowDialog() -eq "OK") { Log-Msg "Installing..." "ADB"; Start-Adb @("install","-r",$ofd.FileName) } })
$btnPushFile.Add_Click({ $ofd = New-Object System.Windows.Forms.OpenFileDialog; if ($ofd.ShowDialog() -eq "OK") { Log-Msg "Sending..." "ADB"; Start-Adb @("push",$ofd.FileName,"/sdcard/Download/") } })
$btnWakePhone.Add_Click({ Start-Adb @("shell","input","keyevent","224") })
$btnScreenshot.Add_Click({
    $out = Join-Path $script:appConfig.recordFolder "_phone_$(Get-Date -Format 'yyyyMMdd_HHmmss').png"
    Start-Adb @("shell","screencap","-p","/sdcard/_scrpn_tmp.png") {
        param($t, $out)
        Start-Adb @("pull","/sdcard/_scrpn_tmp.png",$out) {
            param($t, $out)
            Log-Msg $(if (Test-Path -LiteralPath $out) { "Screenshot saved: $out" } else { "Screenshot failed: $t" }) "ADB"
            Start-Adb @("shell","rm","/sdcard/_scrpn_tmp.png")
        } $out
    } $out
})

# ================= TAB 6: PROFILES =================
$lstProfiles = New-Object System.Windows.Forms.ListBox; $lstProfiles.Location = New-Object System.Drawing.Point(24, 24); $lstProfiles.Size = New-Object System.Drawing.Size(650, 370); $lstProfiles.Font = $fontMono; Style-Input $lstProfiles
$btnProfRun    = New-DarkButton "Launch Selected" 694 24 200 44 $null $true
$btnProfDel    = New-DarkButton "Delete Selected" 694 80 200 38 ([System.Drawing.Color]::FromArgb(127, 29, 29))
$btnProfReload = New-DarkButton "Reload JSON" 694 130 200 36
$tabProfiles.Controls.AddRange(@($lstProfiles,$btnProfRun,$btnProfDel,$btnProfReload))

function Refresh-ProfilesGrid {
    $lstProfiles.Items.Clear()
    $script:loadedProfiles = @(Load-Profiles)
    foreach ($p in $script:loadedProfiles) { [void]$lstProfiles.Items.Add("$($p.name)   [$($p.args -join ' ')]") }
    if ($cmbStartupProf) { Refresh-StartupProfilesCombo }
}
$btnProfReload.Add_Click({ Refresh-ProfilesGrid; Log-Msg "Reloaded _scrcpy_profiles.json" "OK" })
$btnProfRun.Add_Click({ $idx = $lstProfiles.SelectedIndex; if ($idx -ge 0 -and $idx -lt $script:loadedProfiles.Count) { $p = $script:loadedProfiles[$idx]; Start-ScrcpyProcess $p.name @($p.args) } })
$btnProfDel.Add_Click({ $idx = $lstProfiles.SelectedIndex; if ($idx -ge 0 -and $idx -lt $script:loadedProfiles.Count) { $list = [System.Collections.ArrayList]@($script:loadedProfiles); $removed = $list[$idx].name; $list.RemoveAt($idx); Save-ProfilesList $list; Refresh-ProfilesGrid; Log-Msg "Deleted profile '$removed'." "WARN" } })

# ================= TAB 7: THEME, TRAY & GUIDE =================
$tabTheme.Controls.Add((New-Label "Theme Studio — Rich Palettes & Custom Hue Hex Code" 22 14 540 22 $script:clrAccent $fontBold $true))

$tx = 22; $ty = 44
foreach ($kv in $script:themes.GetEnumerator()) {
    $colObj = [System.Drawing.ColorTranslator]::FromHtml($kv.Value)
    $swBtn = New-DarkButton $kv.Key $tx $ty 130 34 ([System.Drawing.Color]::FromArgb([int]($colObj.R*0.35), [int]($colObj.G*0.35), [int]($colObj.B*0.35)))
    $swBtn.FlatAppearance.BorderColor = $colObj
    $swBtn.Tag = $kv.Value
    $swBtn.Add_Click({ if (Apply-AccentColor $this.Tag $true) { Log-Msg "Theme updated to $($this.Tag)" "OK" } })
    $tabTheme.Controls.Add($swBtn)
    $tx += 140; if ($tx -gt 560) { $tx = 22; $ty += 42 }
}

$tabTheme.Controls.Add((New-Label "Custom Hex Color:" 600 44 130 20 $clrMuted))
$txtHexCode = New-Object System.Windows.Forms.TextBox; $txtHexCode.Location = New-Object System.Drawing.Point(600, 68); $txtHexCode.Size = New-Object System.Drawing.Size(110, 26); $txtHexCode.Text = $script:appConfig.accentHex; $txtHexCode.Font = $fontMono; Style-Input $txtHexCode
$pnlHueSwatch = New-Object System.Windows.Forms.Panel; $pnlHueSwatch.Location = New-Object System.Drawing.Point(718, 67); $pnlHueSwatch.Size = New-Object System.Drawing.Size(28, 26); $pnlHueSwatch.BackColor = $script:clrAccent
$btnApplyHex = New-DarkButton "Apply" 754 66 70 28 $null $true
$btnPickHue  = New-DarkButton "Picker..." 830 66 80 28
$tabTheme.Controls.AddRange(@($txtHexCode, $pnlHueSwatch, $btnApplyHex, $btnPickHue))

$btnApplyHex.Add_Click({
    $hex = $txtHexCode.Text.Trim()
    if (Apply-AccentColor $hex $true) { Log-Msg "Applied custom color $hex" "OK" }
    else { [System.Windows.Forms.MessageBox]::Show("Enter a valid 6-digit hex color (e.g. #4a5d23 or #38bdf8).", "Invalid Hex", "OK", "Warning") | Out-Null }
})
$btnPickHue.Add_Click({
    $cd = New-Object System.Windows.Forms.ColorDialog; $cd.Color = $script:clrAccent; $cd.FullOpen = $true
    if ($cd.ShowDialog() -eq "OK") { $hex = "#{0:X2}{1:X2}{2:X2}" -f $cd.Color.R, $cd.Color.G, $cd.Color.B; Apply-AccentColor $hex $true | Out-Null; Log-Msg "Picked custom hue $hex" "OK" }
})

# System Tray Preferences
$tabTheme.Controls.Add((New-Label "System Tray Behavior:" 22 134 220 20 $script:clrAccent $fontBold $true))
$chkMinToTray   = New-Check "Minimize to system tray" 22 158 220 $script:appConfig.minimizeToTray
$chkCloseToTray = New-Check "Close button (X) hides to tray" 248 158 245 $script:appConfig.closeToTray
$chkMinToTray.Add_CheckedChanged({ $script:appConfig.minimizeToTray = $chkMinToTray.Checked; Save-Config $script:appConfig })
$chkCloseToTray.Add_CheckedChanged({ $script:appConfig.closeToTray = $chkCloseToTray.Checked; Save-Config $script:appConfig })

$btnStartupLnk = New-DarkButton "Create Startup Shortcut" 502 154 215 30 $null $true
$btnStartupDel = New-DarkButton "Remove" 725 154 85 30 ([System.Drawing.Color]::FromArgb(127, 29, 29))
$lblStartupSt  = New-Label "" 818 159 95 20 $clrMuted $fontSmall

function Update-StartupStatus {
    if (Test-Path -LiteralPath (Get-StartupShortcutPath)) {
        $lblStartupSt.Text = "Enabled"
        $lblStartupSt.ForeColor = $clrGreen
    } else {
        $lblStartupSt.Text = "Off"
        $lblStartupSt.ForeColor = $clrMuted
    }
}

$btnStartupLnk.Add_Click({
    $script:appConfig.minimizeToTray = $true
    $script:appConfig.startMinimized = $true
    $chkMinToTray.Checked = $true
    Save-Config $script:appConfig
    if (Set-StartupShortcut $true) {
        Update-StartupStatus
        Log-Msg "Created startup shortcut: $(Get-StartupShortcutPath)" "OK"
        [System.Windows.Forms.MessageBox]::Show("Startup shortcut created!`nScrpN will launch minimized to the system tray on Windows sign-in.", "ScrpN Startup", "OK", "Information") | Out-Null
    }
})

$btnStartupDel.Add_Click({
    $script:appConfig.startMinimized = $false
    Save-Config $script:appConfig
    [void](Set-StartupShortcut $false)
    Update-StartupStatus
    Log-Msg "Removed Windows startup shortcut." "WARN"
})

$chkAutoStartupProf = New-Check "Auto-launch profile on startup:" 22 188 220 $script:appConfig.autoLaunchStartup
$cmbStartupProf = New-Object System.Windows.Forms.ComboBox
$cmbStartupProf.Location = New-Object System.Drawing.Point(248, 187)
$cmbStartupProf.Size = New-Object System.Drawing.Size(245, 24)
$cmbStartupProf.DropDownStyle = "DropDownList"
Style-Input $cmbStartupProf

function Refresh-StartupProfilesCombo {
    $cmbStartupProf.Items.Clear()
    foreach ($p in @(Load-Profiles)) { [void]$cmbStartupProf.Items.Add($p.name) }
    if ($script:appConfig.startupProfile -and $cmbStartupProf.Items.Contains($script:appConfig.startupProfile)) {
        $cmbStartupProf.SelectedItem = $script:appConfig.startupProfile
    } elseif ($cmbStartupProf.Items.Count -gt 0) {
        $cmbStartupProf.SelectedIndex = 0
    }
}

$chkAutoStartupProf.Add_CheckedChanged({
    $script:appConfig.autoLaunchStartup = $chkAutoStartupProf.Checked
    Save-Config $script:appConfig
})
$cmbStartupProf.Add_SelectedIndexChanged({
    if ($cmbStartupProf.SelectedItem) {
        $script:appConfig.startupProfile = [string]$cmbStartupProf.SelectedItem
        Save-Config $script:appConfig
    }
})

$tabTheme.Controls.AddRange(@($chkMinToTray, $chkCloseToTray, $btnStartupLnk, $btnStartupDel, $lblStartupSt, $chkAutoStartupProf, $cmbStartupProf))

# ================= TAB 8: TOOLS & DIAGNOSTICS =================
$tabTools.Controls.Add((New-Label "Device Utilities, Export & Diagnostics" 24 18 620 22 $script:clrAccent $fontBold $true))

$toolButtons = @(
    @{ T="Copy Composer Cmd";    X=24;  Y=56;  A={ $pl = @(Build-ComposerStreams); if ($pl.Count -gt 0) { Export-ScrcpyCommand $pl[0].Args } } },
    @{ T="Copy Builder Cmd";     X=244; Y=56;  A={ Export-ScrcpyCommand (Get-BuilderArgs) } },
    @{ T="Open Output Folder";   X=464; Y=56;  A={ Open-RecordFolder } },
    @{ T="Export Activity Log";  X=684; Y=56;  A={ Export-ActivityLog } },

    @{ T="Battery & Thermal";    X=24;  Y=112; A={ $s = Get-SelectedSerial; $a = if ($s) { @("-s",$s,"shell","dumpsys","battery") } else { @("shell","dumpsys","battery") }; Run-AdbDiag "Battery Status" $a } },
    @{ T="List 3rd-Party APKs";  X=244; Y=112; A={ $s = Get-SelectedSerial; $a = if ($s) { @("-s",$s,"shell","pm","list","packages","-3") } else { @("shell","pm","list","packages","-3") }; Run-AdbDiag "Third-Party Packages" $a } },
    @{ T="Display & Density";    X=464; Y=112; A={ $s = Get-SelectedSerial; $a = if ($s) { @("-s",$s,"shell","wm","size") } else { @("shell","wm","size") }; Run-AdbDiag "Display Size" $a } },
    @{ T="scrcpy Version Info";  X=684; Y=112; A={ $v = (& $script:scrcpyExe --version 2>&1) -join "`r`n"; Log-Msg ($v -replace "\r?\n"," | ") "INFO"; [System.Windows.Forms.MessageBox]::Show($v, "scrcpy Version", "OK", "Information") | Out-Null } },

    @{ T="Wireless Pair (IP)";   X=24;  Y=168; A={ Add-Type -AssemblyName Microsoft.VisualBasic; $pair = [Microsoft.VisualBasic.Interaction]::InputBox("Enter IP:PORT and pairing code (e.g. 192.168.1.50:37123 123456):", "ADB Wireless Pair", ""); if ($pair) { $parts = $pair -split "\s+"; if ($parts.Count -ge 2) { $r = & $script:adbExe pair $parts[0] $parts[1] 2>&1; Log-Msg "adb pair -> $r" "ADB" } } } },
    @{ T="Logcat (Last 120)";    X=244; Y=168; A={ $s = Get-SelectedSerial; $a = if ($s) { @("-s",$s,"logcat","-d","-t","120") } else { @("logcat","-d","-t","120") }; Run-AdbDiag "ADB Logcat (Tail)" $a } },
    @{ T="Reboot Device";        X=464; Y=168; A={ if ([System.Windows.Forms.MessageBox]::Show("Reboot connected Android device?", "Confirm Reboot", "YesNo", "Warning") -eq "Yes") { $s = Get-SelectedSerial; if ($s) { & $script:adbExe -s $s reboot 2>&1 | Out-Null } else { & $script:adbExe reboot 2>&1 | Out-Null }; Log-Msg "Sent reboot command." "WARN" } } },
    @{ T="Clear Activity Log";   X=684; Y=168; A={ $txtLog.Clear(); Log-Msg "Activity log cleared." "INFO" } }
)

foreach ($tbDef in $toolButtons) {
    $b = New-DarkButton $tbDef.T $tbDef.X $tbDef.Y 204 42
    $b.Tag = $tbDef.A
    $b.Add_Click({ & $this.Tag })
    $tabTools.Controls.Add($b)
}

$tabTools.Controls.Add((New-Label "Launch / Force-Stop Android App by Package Name:" 24 236 520 20 $clrMuted $fontBold))
$txtPkgName = New-Object System.Windows.Forms.TextBox
$txtPkgName.Location = New-Object System.Drawing.Point(24, 262)
$txtPkgName.Size = New-Object System.Drawing.Size(440, 28)
$txtPkgName.Text = "com.android.settings"
Style-Input $txtPkgName
$btnLaunchPkg = New-DarkButton "Launch App" 478 260 190 32 $null $true
$btnForceStopPkg = New-DarkButton "Force-Stop" 680 260 190 32 ([System.Drawing.Color]::FromArgb(127, 29, 29))
$tabTools.Controls.AddRange(@($txtPkgName, $btnLaunchPkg, $btnForceStopPkg))

$btnLaunchPkg.Add_Click({
    $pkg = $txtPkgName.Text.Trim()
    if (-not $pkg) { return }
    $s = Get-SelectedSerial
    $baseArgs = if ($s) { @("-s",$s) } else { @() }
    $res = & $script:adbExe @baseArgs shell monkey -p $pkg -c android.intent.category.LAUNCHER 1 2>&1
    Log-Msg "Launch $pkg -> $($res -join ' ')" "ADB"
})
$btnForceStopPkg.Add_Click({
    $pkg = $txtPkgName.Text.Trim()
    if (-not $pkg) { return }
    $s = Get-SelectedSerial
    $baseArgs = if ($s) { @("-s",$s) } else { @() }
    $res = & $script:adbExe @baseArgs shell am force-stop $pkg 2>&1
    Log-Msg "Force-stop $pkg -> $($res -join ' ')" "ADB"
})

# --- Activity Log ---
$lblLog = New-Label "Activity Log" 18 552 120 18 $clrMuted $fontBold
$txtLog = New-Object System.Windows.Forms.TextBox; $txtLog.Location = New-Object System.Drawing.Point(14, 572); $txtLog.Size = New-Object System.Drawing.Size(936, 98); $txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = "Vertical"; $txtLog.Font = $fontMono; Style-Input $txtLog
$form.Controls.AddRange(@($lblLog, $txtLog))

# ==============================================================================
# SYSTEM TRAY ICON & RIGHT-CLICK CONTEXT MENU
# ==============================================================================
$script:trayIcon = New-Object System.Windows.Forms.NotifyIcon
$script:trayIcon.Icon = New-TrayIcon $script:clrAccent
$script:trayIcon.Text = "ScrpN v3.5.1 — Idle"
$script:trayIcon.Visible = $true

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$trayMenu.BackColor = $clrPanel
$trayMenu.ForeColor = $clrText

function Add-TrayItem([string]$label, [scriptblock]$action, [bool]$bold = $false) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem($label)
    if ($bold) { $mi.Font = $fontBold }
    $mi.ForeColor = $clrText
    $mi.Add_Click($action)
    [void]$trayMenu.Items.Add($mi)
    return $mi
}

function Restore-FromTray {
    $form.Show()
    $form.ShowInTaskbar = $true
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    $form.Activate()
}

function Hide-ToTray {
    $form.Hide()
    $form.ShowInTaskbar = $false
    if (-not $script:trayNotified) {
        $script:trayNotified = $true
        $script:trayIcon.ShowBalloonTip(2500, "ScrpN v3.5.1", "Running in the system tray. Right-click for quick presets or double-click to restore.", [System.Windows.Forms.ToolTipIcon]::Info)
    }
}

Add-TrayItem "Open ScrpN" { Restore-FromTray } $true | Out-Null
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

Add-TrayItem "Screen + Audio (Normal)" { Start-ScrcpyProcess "Screen + Audio" @() } | Out-Null
Add-TrayItem "Audio Only (No Window)"  { Start-ScrcpyProcess "Audio Only" @("--no-video","--no-control","--no-window") } | Out-Null
Add-TrayItem "Mic Only (No Window)"    { Start-ScrcpyProcess "Mic Only" @("--no-video","--no-control","--no-window","--audio-source=mic") } | Out-Null
Add-TrayItem "Screen OFF + Audio"      { Start-ScrcpyProcess "Screen OFF + Audio" @("--turn-screen-off","--stay-awake") } | Out-Null
Add-TrayItem "Game Mode (120fps)"      { Start-ScrcpyProcess "Game Mode" @("--max-fps=120","--video-bit-rate=12M","--video-codec=h265","--stay-awake") } | Out-Null

[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
Add-TrayItem "Stop All Streams" { Stop-AllScrcpy } | Out-Null
Add-TrayItem "Exit ScrpN" {
    $script:isExiting = $true
    $script:trayIcon.Visible = $false
    $script:trayIcon.Dispose()
    $form.Close()
} | Out-Null

$script:trayIcon.ContextMenuStrip = $trayMenu
$script:trayIcon.Add_DoubleClick({ Restore-FromTray })

# --- Device Refresh & Events ---
function Refresh-Devices([scriptblock]$then) {
    Start-Tool $script:adbExe @("devices") {
        param($t, $then)
        $old = Get-SelectedSerial
        $cmbDevices.Items.Clear(); [void]$cmbDevices.Items.Add("(Auto)")
        $pick = 0
        foreach ($m in [regex]::Matches($t, "(?m)^(\S+)\t(device|unauthorized|offline)")) {
            $i = $cmbDevices.Items.Add("$($m.Groups[1].Value) [$($m.Groups[2].Value)]")
            if ($m.Groups[1].Value -eq $old -or $pick -eq 0) { $pick = $i }
        }
        $cmbDevices.SelectedIndex = $pick
        if ($then) { & $then }
    } $then
}

# Drag & drop: .apk installs, other files go to /Download
$form.AllowDrop = $true
$form.Add_DragEnter({ param($src, $e) if ($e.Data.GetDataPresent("FileDrop")) { $e.Effect = "Copy" } })
$form.Add_DragDrop({ param($src, $e)
    foreach ($f in $e.Data.GetData("FileDrop")) {
        Log-Msg "Sending $f ..." "ADB"
        if ($f -like "*.apk") { Start-Adb @("install","-r",$f) } else { Start-Adb @("push",$f,"/sdcard/Download/") }
    }
})

$btnRefresh.Add_Click({ Refresh-Devices; Log-Msg "Refreshed ADB device list." "INFO" })
$btnTrayMin.Add_Click({ Hide-ToTray })
$btnStopAll.Add_Click({ Stop-AllScrcpy })

$form.Add_Resize({
    if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized -and $script:appConfig.minimizeToTray) {
        Hide-ToTray
    }
})

$form.Add_FormClosing({
    param($sender, $e)
    if (-not $script:isExiting -and $script:appConfig.closeToTray) {
        $e.Cancel = $true
        Hide-ToTray
        return
    }
    $timer.Stop()
    Stop-AllScrcpy
    if ($script:trayIcon) {
        $script:trayIcon.Visible = $false
        $script:trayIcon.Dispose()
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1500
$timer.Add_Tick({ Update-ProcessStatus })
$timer.Start()

# --- Startup Init ---
Apply-AccentColor $script:appConfig.accentHex $false | Out-Null
Refresh-ProfilesGrid
Update-StartupStatus
Log-Msg "ScrpN v3.5.1 ready with System Tray support. Owner: SSTRPN (Based on scrcpy)." "OK"
Log-Msg "Using scrcpy: $($script:scrcpyExe)" "INFO"
$script:tBuild = $script:sw.Elapsed.TotalSeconds
# --- Language (Farsi) ---
$script:fa = @{
 "Quick Presets"="شروع سریع"; "Smart Composer"="ترکیب هوشمند"; "Camera & Record"="دوربین و ضبط"; "Wireless & ADB"="بی‌سیم و ADB"
 "Profiles"="پروفایل‌ها"; "Pro Builder"="حرفه‌ای"; "Tools & Diag"="ابزارها"; "Appearance"="ظاهر"
 "Screen + Audio`n(Normal Mirroring)"="تصویر و صدا`n(حالت عادی)"; "Audio Only`n(No Window, USB Audio)"="فقط صدا`n(بدون پنجره)"
 "Screen Only`n(No Audio Forwarding)"="فقط تصویر`n(بدون صدا)"; "Screen OFF + Audio`n(Stay Awake)"="صفحه گوشی خاموش`n(همراه صدا)"
 "Always on Top`n+ Audio + Stay Awake"="همیشه رو`n(همراه صدا)"; "Screen OFF + Top`n+ Audio + Stay Awake"="صفحه خاموش + همیشه رو"
 "Game Mode`n(120fps / 12M / H.265)"="حالت بازی`n(120fps)"; "Virtual Display`n(1920x1080/240 Desktop)"="نمایشگر مجازی"
 "Gamepad + Screen`n(UHID Controller Mode)"="دسته بازی"; "OTG Mode`n(No USB Debug / Mouse+KB)"="حالت OTG`n(ماوس و کیبورد)"
 "Low Latency`n(720p / 4M / 60fps)"="تأخیر کم`n(720p)"; "Record Screen + Audio`n(Save MP4)"="ضبط تصویر و صدا"
 "Device:"="دستگاه:"; "Refresh"="تازه‌سازی"; "Hide"="پنهان"; "Stop All"="توقف همه"; "Idle"="آماده"; "Active"="فعال"; "Activity Log"="گزارش فعالیت"
 "LAUNCH MY SELECTION"="اجرای انتخاب من"; "Save Selection as Profile"="ذخیره به‌عنوان پروفایل"; "Reset Checks"="پاک کردن"
 "Video (Mirror Screen)"="تصویر گوشی"; "Phone Audio (to PC)"="صدای گوشی"; "Phone Mic (Voice Stream)"="میکروفون گوشی"; "Record to MP4"="ضبط ویدیو"
 "Turn Phone Screen OFF"="خاموش کردن صفحه گوشی"; "Keep Phone Awake"="بیدار نگه داشتن گوشی"; "Window Always on Top"="پنجره همیشه رو"
 "Launch Selected"="اجرا"; "Delete Selected"="حذف"; "Connect Wi-Fi"="اتصال"; "2. Connect Wi-Fi"="۲. اتصال وای‌فای"; "1. Enable Wi-Fi mode (USB)"="۱. فعال‌سازی وای‌فای (USB)"
 "Install APK on Phone..."="نصب برنامه (APK)"; "Push File to /Download..."="ارسال فایل"; "Save Phone Screenshot"="اسکرین‌شات"; "Restart ADB Server"="راه‌اندازی مجدد ADB"
 "Minimize to system tray"="کوچک شدن در سینی سیستم"; "Close button (X) hides to tray"="دکمه بستن، پنهان کند"
 "App background"="رنگ برنامه"; "Language"="زبان"; "Open ScrpN"="باز کردن ScrpN"; "Stop All Streams"="توقف همه"; "Exit ScrpN"="خروج"
 "Click a card to start. Drag an APK or file onto the window to send it."="برای شروع روی یک کارت بزنید. برای ارسال، فایل یا APK را روی پنجره بکشید."
}
function T([string]$k) { if ($script:appConfig.language -eq "fa" -and $script:fa.ContainsKey($k)) { $script:fa[$k] } else { $k } }

function Get-AllControls($root) { foreach ($c in $root.Controls) { $c; Get-AllControls $c } }

# --- Navigation bar (replaces the system tab headers so it follows the theme) ---
$tabs.Appearance = "FlatButtons"; $tabs.SizeMode = "Fixed"; $tabs.ItemSize = New-Object System.Drawing.Size(0, 1)
$tabs.Location = New-Object System.Drawing.Point(14, 122); $tabs.Size = New-Object System.Drawing.Size(936, 436)
$lblLog.Top = 562; $txtLog.Top = 582; $txtLog.Height = 88
$script:nav = @()
for ($i = 0; $i -lt $tabs.TabPages.Count; $i++) {
    $b = New-DarkButton $tabs.TabPages[$i].Text.Trim() (14 + $i * 117) 80 113 36
    $b.Tag = $i; $b.Add_Click({ $tabs.SelectedIndex = $this.Tag })
    $form.Controls.Add($b); $script:nav += $b
}
function Update-Nav {
    foreach ($b in $script:nav) {
        $on = $b.Tag -eq $tabs.SelectedIndex; $c = $script:clrAccent
        $b.BackColor = if ($on) { [System.Drawing.Color]::FromArgb([int]($c.R*.55), [int]($c.G*.55), [int]($c.B*.55)) } else { $script:clrCard }
        $b.ForeColor = if ($on) { [System.Drawing.Color]::White } else { $script:clrText }
    }
}
$tabs.Add_SelectedIndexChanged({ Update-Nav })

# --- Whole-app color: the full palette is derived from one background color ---
function Set-Surface([string]$hex) {
    $bg = Parse-HexColor $hex
    if (-not $bg) { return }
    $light = (0.299*$bg.R + 0.587*$bg.G + 0.114*$bg.B) -gt 140
    $shade = { param($d) [System.Drawing.Color]::FromArgb([Math]::Max(0,[Math]::Min(255,$bg.R+$d)), [Math]::Max(0,[Math]::Min(255,$bg.G+$d)), [Math]::Max(0,[Math]::Min(255,$bg.B+$d))) }
    $new = @{
        Bg = $bg
        Input = & $shade $(if ($light) { -3 } else { 4 })
        Panel = & $shade $(if ($light) { -7 } else { 9 })
        Card  = & $shade $(if ($light) { -18 } else { 19 })
        Text  = if ($light) { [System.Drawing.Color]::FromArgb(20,24,32) } else { [System.Drawing.Color]::FromArgb(241,245,249) }
        Muted = if ($light) { [System.Drawing.Color]::FromArgb(80,90,105) } else { [System.Drawing.Color]::FromArgb(148,163,184) }
    }
    $back = @{}; foreach ($n in "Bg","Input","Panel","Card") { $back[(Get-Variable "clr$n" -Scope Script -ValueOnly).ToArgb()] = $new[$n] }
    $fore = @{}; foreach ($n in "Text","Muted") { $fore[(Get-Variable "clr$n" -Scope Script -ValueOnly).ToArgb()] = $new[$n] }
    foreach ($c in @($form) + @(Get-AllControls $form)) {
        if ($c.Name -eq "swatch") { continue }
        $hit = $back.ContainsKey($c.BackColor.ToArgb())
        if ($c -is [System.Windows.Forms.Button] -and -not $hit) { continue }
        if ($hit) { $c.BackColor = $back[$c.BackColor.ToArgb()] }
        if ($fore.ContainsKey($c.ForeColor.ToArgb())) { $c.ForeColor = $fore[$c.ForeColor.ToArgb()] }
    }
    foreach ($n in $new.Keys) { Set-Variable "clr$n" $new[$n] -Scope Script }
    $trayMenu.BackColor = $clrPanel
    foreach ($m in $trayMenu.Items) { $m.ForeColor = $clrText }
    Update-Nav
}

# --- Appearance page: background themes + language ---
$tabTheme.Controls.Add((New-Label (T "App background") 22 232 400 22 $script:clrAccent $fontBold $true))
$x = 22
foreach ($kv in ([ordered]@{ "Midnight"="#101218"; "Black"="#000000"; "Graphite"="#202124"; "Navy"="#0b1630"; "Forest"="#0f1c17"; "Plum"="#1c1226"; "Light"="#eef1f6" }).GetEnumerator()) {
    $b = New-DarkButton $kv.Key $x 262 100 40 ([System.Drawing.ColorTranslator]::FromHtml($kv.Value))
    $b.Name = "swatch"; $b.Tag = $kv.Value
    if ($kv.Key -eq "Light") { $b.ForeColor = [System.Drawing.Color]::Black } else { $b.ForeColor = [System.Drawing.Color]::White }
    $b.Add_Click({ Set-Surface $this.Tag; $script:appConfig.bgHex = $this.Tag; Save-Config $script:appConfig })
    $tabTheme.Controls.Add($b); $x += 108
}
$btnBg = New-DarkButton "Custom..." $x 262 100 40
$btnBg.Add_Click({
    $cd = New-Object System.Windows.Forms.ColorDialog; $cd.FullOpen = $true
    if ($cd.ShowDialog() -eq "OK") {
        $h = "#{0:X2}{1:X2}{2:X2}" -f $cd.Color.R, $cd.Color.G, $cd.Color.B
        Set-Surface $h; $script:appConfig.bgHex = $h; Save-Config $script:appConfig
    }
})
$btnLang = New-DarkButton $(if ($script:appConfig.language -eq "fa") { "English" } else { "فارسی" }) 22 326 200 42 $null $true
$btnLang.Add_Click({
    $toFa = $script:appConfig.language -ne "fa"
    $script:appConfig.language = if ($toFa) { "fa" } else { "en" }
    if ($toFa) { $script:appConfig.showWelcome = $true }
    Save-Config $script:appConfig
    $q = if ($toFa) { "برای اعمال، برنامه دوباره اجرا شود؟ پخش‌های فعال متوقف می‌شوند." } else { "Restart now to apply? Active streams will stop." }
    if ([System.Windows.Forms.MessageBox]::Show($q, "ScrpN", "YesNo") -ne "Yes") { return }
    if ($script:isCompiledExe) { Start-Process (Join-Path $script:appDir "_ScrpN.exe") }
    else { Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`"" }
    $script:isExiting = $true; $form.Close()
})
$tabTheme.Controls.Add((New-Label "Language" 232 338 120 22 $clrMuted))
$tabTheme.Controls.AddRange(@($btnBg, $btnLang))

$tabQuick.Controls.Add((New-Label "Click a card to start. Drag an APK or file onto the window to send it." 22 408 880 22 $clrMuted))

if ($script:appConfig.language -eq "fa") {
    foreach ($c in @(Get-AllControls $form)) {
        if ($c -isnot [System.Windows.Forms.TextBox] -and $c -isnot [System.Windows.Forms.ComboBox] -and $script:fa.ContainsKey($c.Text.Trim())) {
            $c.Text = T $c.Text.Trim(); $c.RightToLeft = "Yes"
        }
    }
    foreach ($m in $trayMenu.Items) { if ($m.Text) { $m.Text = T $m.Text } }
}
Set-Surface $script:appConfig.bgHex

function Show-Welcome {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = "ScrpN"; $d.ClientSize = New-Object System.Drawing.Size(520, 400); $d.StartPosition = "CenterScreen"
    $d.FormBorderStyle = "FixedDialog"; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.BackColor = $clrPanel
    $isFa = $script:appConfig.language -eq "fa"
    if ($isFa) {
        $msg = "از اینکه ScrpN را انتخاب کردید سپاسگزاریم!`n`nساخته SSTRPN بر پایه scrcpy. با تشکر ویژه از Genymobile و Romain Vimont.`n`nبرای شروع: USB debugging را روشن کنید، گوشی را وصل کنید و یک کارت را بزنید."
        $neverText = "دیگر نشان نده"; $okText = "شروع"
    } else {
        $msg = "Thank you for using ScrpN!`n`nBuilt by SSTRPN on top of scrcpy. Special thanks to Genymobile and Romain Vimont.`n`nTo start: turn on USB debugging, plug in your phone and pick a card."
        $neverText = "Never show again"; $okText = "Get started"
    }
    $l1 = New-Label $msg 24 24 472 270 $clrText $fontBig
    $never = New-Check $neverText 24 320 280
    $never.ForeColor = $clrText
    $ok = New-DarkButton $okText 320 345 176 40 $null $true
    if ($isFa) { $l1.RightToLeft = "Yes"; $never.RightToLeft = "Yes" }
    $ok.ForeColor = [System.Drawing.Color]::White
    $ok.BackColor = [System.Drawing.Color]::FromArgb([int]($script:clrAccent.R*.55), [int]($script:clrAccent.G*.55), [int]($script:clrAccent.B*.55))
    $ok.DialogResult = "OK"; $d.AcceptButton = $ok
    $d.Controls.AddRange(@($l1, $never, $ok))
    [void]$d.ShowDialog($form)
    if ($never.Checked) { $script:appConfig.showWelcome = $false; Save-Config $script:appConfig }
    $d.Dispose()
}

# --- First run: get scrcpy from its official GitHub release ---
function Install-Scrcpy([scriptblock]$then) {
    $fa = $script:appConfig.language -eq "fa"
    $q = if ($fa) { "scrcpy پیدا نشد. اکنون از GitHub رسمی دانلود شود؟" } else { "scrcpy was not found. Download it now from its official GitHub page?" }
    if ([System.Windows.Forms.MessageBox]::Show($q, "ScrpN", "YesNo", "Question") -ne "Yes") { return }
    $code = @'
param($dest)
$ErrorActionPreference = "Stop"; $ProgressPreference = "SilentlyContinue"
$tmp = Join-Path $env:TEMP "_scrpn_scrcpy"
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Write-Host "Downloading scrcpy, please wait..."
    $rel = Invoke-RestMethod "https://api.github.com/repos/Genymobile/scrcpy/releases/latest"
    $asset = $rel.assets | Where-Object { $_.name -like "scrcpy-win64-v*.zip" } | Select-Object -First 1
    if (-not $asset) { throw "No Windows download found in the latest release." }
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item $tmp -ItemType Directory | Out-Null
    $zip = Join-Path $tmp $asset.name
    Invoke-WebRequest $asset.browser_download_url -OutFile $zip -UseBasicParsing
    if ($asset.digest -ne "sha256:$((Get-FileHash $zip -Algorithm SHA256).Hash)") { throw "Checksum check failed." }
    Expand-Archive $zip -DestinationPath $tmp
    $exe = Get-ChildItem $tmp -Recurse -Filter scrcpy.exe | Select-Object -First 1
    Copy-Item (Join-Path $exe.DirectoryName "*") $dest -Recurse -Force
    Remove-Item $tmp -Recurse -Force
} catch {
    Write-Host "Failed: $($_.Exception.Message)" -ForegroundColor Red
    Read-Host "Press Enter to close"
}
'@
    $file = Join-Path $env:TEMP "_scrpn_get_scrcpy.ps1"
    Set-Content -LiteralPath $file -Value $code -Encoding UTF8
    $p = Start-Process powershell.exe -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$file`" -dest `"$($script:appDir)`""
    [void]$script:jobs.Add(@{ P = $p; O = $null; E = $null; State = $then; Done = {
        param($t, $then)
        $script:scrcpyExe = Resolve-Tool "scrcpy.exe"; $script:adbExe = Resolve-Tool "adb.exe"
        if (Test-Path -LiteralPath $script:scrcpyExe) { Log-Msg "scrcpy is ready." "OK"; & $then }
        else { Log-Msg "scrcpy was not installed. Restart ScrpN to try again." "ERR" }
    } })
    $jobTimer.Start()
}

function Start-Adb-Session {
    Start-Tool $script:adbExe @("start-server") {
        $ready = { Refresh-Devices { Launch-StartupProfileIfConfigured } }
        if ($script:appConfig.autoConnect -and $script:appConfig.lastWifiIp) {
            Start-Tool $script:adbExe @("connect", $script:appConfig.lastWifiIp) { param($t, $next) Log-Msg $t "ADB"; & $next } $ready
        } else { & $ready }
    } $null -NoCapture
}

$tabs.Anchor = "Top,Left,Right"
$txtLog.Anchor = "Top,Bottom,Left,Right"
# --- Scale all content with the window ---
$script:design = $form.ClientSize
$script:fontCache = @{}
$script:layout = foreach ($c in @(Get-AllControls $form)) {
    if ($c -is [System.Windows.Forms.TabPage]) { continue }
    if ($c -is [System.Windows.Forms.ListBox]) { $c.IntegralHeight = $false }
    if ($c.Dock -eq "None") { $c.Anchor = "Top,Left" }
    @{ C = $c; B = $c.Bounds; F = $c.Font }
}
function Update-Scale {
    if ($form.WindowState -eq "Minimized") { return }
    $x = $form.ClientSize.Width / $script:design.Width
    $y = $form.ClientSize.Height / $script:design.Height
    $f = [Math]::Min($x, $y)
    $form.SuspendLayout()
    foreach ($i in $script:layout) {
        $c = $i.C; $b = $i.B
        $size = [Math]::Round($i.F.Size * $f, 1)
        $key = "$($i.F.Name)|$size|$($i.F.Style)"
        if (-not $script:fontCache[$key]) { $script:fontCache[$key] = New-Object System.Drawing.Font($i.F.FontFamily, [single]$size, $i.F.Style) }
        $c.Font = $script:fontCache[$key]
        if ($c.Dock -eq "None") { $c.SetBounds([int]($b.X*$x), [int]($b.Y*$y), [int]($b.Width*$x), [int]($b.Height*$y)) }
        elseif ($c.Dock -eq "Top" -or $c.Dock -eq "Bottom") { $c.Height = [int]($b.Height*$y) }
    }
    $form.ResumeLayout()
}
# wait until resizing pauses, so dragging stays smooth
$scaleTimer = New-Object System.Windows.Forms.Timer
$scaleTimer.Interval = 100
$scaleTimer.Add_Tick({ $scaleTimer.Stop(); Update-Scale })
$form.Add_ClientSizeChanged({ $scaleTimer.Stop(); $scaleTimer.Start() })

$form.Add_Shown({
    if ($script:splash) { $script:splash.Close(); $script:splash.Dispose() }
    Log-Msg ("Load seconds: setup {0:N1}, window {1:N1}, total {2:N1}" -f $script:tSetup, $script:tBuild, $script:sw.Elapsed.TotalSeconds) "INFO"
})
$form.Add_Shown({
    if ($script:startMinArg) { Hide-ToTray } elseif ($script:appConfig.showWelcome) { Show-Welcome } elseif ($script:appConfig.startMinimized) { Hide-ToTray }
    if ((Test-Path -LiteralPath $script:scrcpyExe) -and (Test-Path -LiteralPath $script:adbExe)) { Start-Adb-Session }
    else { Install-Scrcpy { Start-Adb-Session } }
})
[System.Windows.Forms.Application]::Run($form)
