<#
.SYNOPSIS
    Ambaan Wi-Fi Guard v3.1 - Fixed & Complete
    Merged from: Ambaan-Widget.ps1 (Part1 clean WinForms frame),
                 WiFi-Floating-Widget.ps1 (full networking/DNS/discovery),
                 Ambaan-Desktop/main.py (device table, history, alert UX).
    New: starts hidden (tray-only), default auto-run on login,
         Ctrl+Alt+W / tray-left-click to show/hide.
    Requires: Windows 10/11, PowerShell 5.1, no admin for normal use.
#>
param([switch]$AtLogin, [switch]$Analyzer, [switch]$StartHidden)

$ErrorActionPreference = 'Continue'

# ---------------------------------------------------------------------------
# Single instance
# ---------------------------------------------------------------------------
$script:Mutex = New-Object System.Threading.Mutex($false, 'Global\AmbaanWiFiGuardV3')
$script:Owned = $false
try { $script:Owned = $script:Mutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $script:Owned = $true }
if (-not $script:Owned) { $script:Mutex.Dispose(); exit 0 }

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
$script:Root      = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:AssetsDir = Join-Path $script:Root 'assets'
$script:DataDir   = Join-Path $script:Root 'MonitorData'
$script:LogPath   = Join-Path $script:DataDir 'ambaan.log'
$script:SettingsP = Join-Path $script:DataDir 'settings.json'
$script:DevicesP  = Join-Path $script:DataDir 'devices.json'
$script:HistoryP  = Join-Path $script:DataDir 'history.csv'
$script:AlertsP   = Join-Path $script:DataDir 'alerts.json'
New-Item -ItemType Directory -Force -Path $script:DataDir, $script:AssetsDir | Out-Null

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
function Write-Log {
    param([string]$M, [string]$L = 'INFO')
    try {
        if ((Test-Path $script:LogPath) -and (Get-Item $script:LogPath).Length -gt 262144) {
            $t = Get-Content $script:LogPath -Tail 150
            $t | Set-Content $script:LogPath -Encoding UTF8
        }
        Add-Content $script:LogPath "$(Get-Date -Format s) [$L] $M" -Encoding UTF8
    } catch {}
}

# ---------------------------------------------------------------------------
# Analyzer shortcut (--Analyzer flag just launches the report script)
# ---------------------------------------------------------------------------
if ($Analyzer) {
    $ap = Join-Path $script:Root 'WiFiNetworkAnalyzerPro.ps1'
    if (Test-Path $ap) { Start-Process powershell.exe "-NoProfile -ExecutionPolicy Bypass -File `"$ap`"" }
    if ($script:Owned) { $script:Mutex.ReleaseMutex() }
    $script:Mutex.Dispose(); exit 0
}

if ($AtLogin) { Write-Log 'AtLogin: waiting 45s for Wi-Fi...'; Start-Sleep 45 }

# ---------------------------------------------------------------------------
# Load NetSafety DNS module
# ---------------------------------------------------------------------------
$nsp = Join-Path $script:Root 'NetSafety.ps1'
if (Test-Path $nsp) { . $nsp }

# ---------------------------------------------------------------------------
# Assemblies
# ---------------------------------------------------------------------------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName PresentationCore
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------------------
# C# helper class: AmbaanForm
#   - DoubleBuffered, rounded corners via GDI region
#   - ShowWithoutActivation (never steals focus)
#   - Ctrl+Alt+W global hotkey via WndProc
#   - Toggle() show/hide
# ---------------------------------------------------------------------------
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Runtime.InteropServices;

public class AmbaanForm : Form {
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("gdi32.dll")]  static extern IntPtr CreateRoundRectRgn(int nLeft,int nTop,int nRight,int nBottom,int nWidthEllipse,int nHeightEllipse);

    public event EventHandler ToggleRequested;

    public AmbaanForm() {
        DoubleBuffered = true;
        SetStyle(ControlStyles.ResizeRedraw, true);
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams {
        get {
            var p = base.CreateParams;
            p.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
            p.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW
            return p;
        }
    }

    public void BindHotkey()   { RegisterHotKey(Handle, 1, 0x0006, 0x57); } // MOD_CTRL|MOD_ALT + W
    public void UnbindHotkey() { UnregisterHotKey(Handle, 1); }

    public void Toggle() {
        if (Visible) { Hide(); }
        else         { Show(); ShowWindow(Handle, 4); } // SW_SHOWNOACTIVATE
    }

    public void ApplyRound(int r) {
        if (Width < 24 || Height < 24) return;
        IntPtr rgn = CreateRoundRectRgn(0, 0, Width+1, Height+1, r, r);
        Region = Region.FromHrgn(rgn);
    }

    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0312 && m.WParam.ToInt32() == 1 && ToggleRequested != null)
            ToggleRequested(this, EventArgs.Empty);
        base.WndProc(ref m);
    }

    protected override void OnSizeChanged(EventArgs e) {
        base.OnSizeChanged(e);
        ApplyRound(18);
    }
}
'@

# ---------------------------------------------------------------------------
# Colour palette & fonts
# ---------------------------------------------------------------------------
$C = @{
    Bg      = [System.Drawing.Color]::FromArgb(11,  17,  26)
    Card    = [System.Drawing.Color]::FromArgb(21,  31,  44)
    Border  = [System.Drawing.Color]::FromArgb(38,  56,  76)
    Teal    = [System.Drawing.Color]::FromArgb(45, 212, 191)
    Blue    = [System.Drawing.Color]::FromArgb(56, 189, 248)
    Warn    = [System.Drawing.Color]::FromArgb(245,158,  11)
    Danger  = [System.Drawing.Color]::FromArgb(239, 68,  68)
    Text    = [System.Drawing.Color]::FromArgb(227,237, 243)
    Muted   = [System.Drawing.Color]::FromArgb(130,148, 170)
    Green   = [System.Drawing.Color]::FromArgb(34, 197,  94)
}

$FTitle = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$FBold  = New-Object System.Drawing.Font('Segoe UI', 9,  [System.Drawing.FontStyle]::Bold)
$FNorm  = New-Object System.Drawing.Font('Segoe UI', 9)
$FSmall = New-Object System.Drawing.Font('Segoe UI', 8)
$FMono  = New-Object System.Drawing.Font('Consolas', 8)
$FBig   = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
function Get-Defaults {
    return [ordered]@{
        SlowMbps      = 10
        GoodMbps      = 50
        GoodAlertMode = 'OncePerDay'   # OncePerDay | EveryTime | Off
        IntervalMin   = 30             # 15 | 30 | 60 | 120
        Voice         = $true
        Character     = 'Ambaan'       # Ambaan | Dhamu
        StartWithWin  = $true          # default ON
        StartNotified = $false
        Corner        = 'BR'           # TL | TR | BL | BR
        LastGoodDate  = ''
        AutoSpeed     = $false
        StartHidden   = $false         # default: visible on first run so user sees the widget!
        HideAnimation = $false         # hide Ambaan/Dhamu GIF animation
        SilentMode    = $false         # no popup windows; tray balloons for security alerts only
        ShowCharacter = $true          # show/hide the Ambaan/Dhamu character
    }
}

function Load-Settings {
    $d = Get-Defaults
    if (Test-Path $script:SettingsP) {
        try {
            $r = Get-Content $script:SettingsP -Raw | ConvertFrom-Json
            foreach ($k in @($d.Keys)) {
                if ($null -ne $r.$k) { $d[$k] = $r.$k }
            }
        } catch { Write-Log "Settings load: $_" 'WARN' }
    }
    return [pscustomobject]$d
}

function Save-Settings {
    param($S)
    try {
        $S | ConvertTo-Json -Depth 4 | Set-Content "$($script:SettingsP).tmp" -Encoding UTF8
        Move-Item "$($script:SettingsP).tmp" $script:SettingsP -Force
    } catch { Write-Log "Settings save: $_" 'ERROR' }
}

$script:Cfg = Load-Settings

# ---------------------------------------------------------------------------
# Windows Startup shortcut (default ON)
# ---------------------------------------------------------------------------
function Sync-Startup {
    param([bool]$Enable)
    $exe = Join-Path $script:Root 'AmbaanWiFiGuard-AllInOne.exe'
    $ps  = $MyInvocation.ScriptName
    $regKey = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
    $regName = 'AmbaanWiFiGuard'

    # Try shortcut in Startup folder first
    $startupDir = try { [Environment]::GetFolderPath('Startup') } catch { '' }
    $lnk = if ($startupDir) { Join-Path $startupDir 'Ambaan Wi-Fi Guard.lnk' } else { $null }

    try {
        if ($Enable) {
            # Shortcut method (preferred)
            if ($lnk) {
                $wsh = New-Object -ComObject WScript.Shell
                $sc  = $wsh.CreateShortcut($lnk)
                if (Test-Path $exe) {
                    $sc.TargetPath  = $exe
                    $sc.Arguments   = '--atlogin'
                } else {
                    $sc.TargetPath  = 'powershell.exe'
                    $sc.Arguments   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$ps`" -AtLogin"
                }
                $sc.WorkingDirectory = $script:Root
                $sc.WindowStyle      = 7
                $sc.Description      = 'Ambaan Wi-Fi Guard'
                $sc.Save()
            }
            # Registry fallback (always set for reliability)
            $regVal = if (Test-Path $exe) { "`"$exe`" --atlogin" } else { "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$ps`" -AtLogin" }
            Set-ItemProperty -Path $regKey -Name $regName -Value $regVal -ErrorAction SilentlyContinue
        } else {
            if ($lnk -and (Test-Path $lnk)) { Remove-Item $lnk -Force -ErrorAction SilentlyContinue }
            Remove-ItemProperty -Path $regKey -Name $regName -ErrorAction SilentlyContinue
        }
    } catch { Write-Log "Startup shortcut: $_" 'WARN' }
}

# ---------------------------------------------------------------------------
# Character asset resolver
# ---------------------------------------------------------------------------
function Get-Characters {
    $chars = New-Object 'System.Collections.Generic.List[string]'
    $chars.Add('Ambaan'); $chars.Add('Dhamu')
    Get-ChildItem $script:AssetsDir -Filter '*.gif' -ErrorAction SilentlyContinue |
        Where-Object { $_.BaseName -notmatch '-(new-device|slow-wifi|fast-wifi)$' } |
        ForEach-Object {
            $n = (Get-Culture).TextInfo.ToTitleCase($_.BaseName)
            if (-not $chars.Contains($n)) { $chars.Add($n) }
        }
    return $chars.ToArray()
}

function Resolve-Asset {
    param([string]$Char, [string]$Kind)
    $pre = $Char.ToLowerInvariant()
    $gif = $null; $mp3 = $null
    foreach ($c in @("$script:AssetsDir\$pre-$Kind.gif","$script:AssetsDir\$pre.gif","$script:AssetsDir\$Kind.gif","$script:AssetsDir\new-device.gif")) {
        if (Test-Path $c) { $gif = $c; break }
    }
    foreach ($c in @("$script:AssetsDir\$pre-$Kind.mp3","$script:AssetsDir\$Kind.mp3")) {
        if (Test-Path $c) { $mp3 = $c; break }
    }
    return [pscustomobject]@{ Gif=$gif; Mp3=$mp3 }
}

# ---------------------------------------------------------------------------
# Audio + loudness-envelope GIF animation
# ---------------------------------------------------------------------------
$script:Player   = New-Object System.Windows.Media.MediaPlayer
$script:Envelope = @()
$script:AudioSW  = New-Object System.Diagnostics.Stopwatch

function Get-Envelope {
    param([string]$Mp3)
    if (-not $Mp3 -or -not (Test-Path $Mp3)) { return @() }
    $ep = [System.IO.Path]::ChangeExtension($Mp3, '.env.json')
    if (Test-Path $ep) {
        try {
            $d = Get-Content $ep -Raw | ConvertFrom-Json
            if ($d -is [array]) { return @($d) }
        } catch {}
    }
    $ff = Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
    if ($ff) {
        try {
            $tmp = [System.IO.Path]::GetTempFileName()
            & $ff.Source -y -i $Mp3 -ac 1 -ar 250 -f u8 $tmp 2>$null
            if (Test-Path $tmp) {
                $b = [System.IO.File]::ReadAllBytes($tmp)
                Remove-Item $tmp -Force -ErrorAction SilentlyContinue
                $env = @()
                for ($i = 0; $i -lt $b.Length; $i += 10) {
                    $mx = 0.0
                    for ($j = $i; $j -le [math]::Min($i+9, $b.Length-1); $j++) {
                        $a = [math]::Abs($b[$j]-128)/128.0
                        if ($a -gt $mx) { $mx = $a }
                    }
                    $env += [math]::Round($mx, 3)
                }
                $env | ConvertTo-Json -Compress | Set-Content $ep -Encoding UTF8
                return $env
            }
        } catch {}
    }
    return @()
}

function Play-Voice {
    param([string]$Mp3)
    $script:Envelope = Get-Envelope $Mp3
    $script:AudioSW.Restart()
    if (-not $script:Cfg.Voice -or -not $Mp3 -or -not (Test-Path $Mp3)) { return }
    try {
        $script:Player.Stop()
        $script:Player.Open([Uri]$Mp3)
        $script:Player.Play()
    } catch {}
}

# ---------------------------------------------------------------------------
# Device store
# ---------------------------------------------------------------------------
$script:Devices = @{}
function Load-Devices {
    if (Test-Path $script:DevicesP) {
        try {
            (Get-Content $script:DevicesP -Raw | ConvertFrom-Json) |
                ForEach-Object { if ($_.Mac) { $script:Devices[$_.Mac] = $_ } }
        } catch {}
    }
}
function Save-Devices {
    try {
        @($script:Devices.Values) | ConvertTo-Json -Depth 4 |
            Set-Content $script:DevicesP -Encoding UTF8
    } catch {}
}
Load-Devices

# Alert log
$script:AlertLog = @()
if (Test-Path $script:AlertsP) {
    try { $script:AlertLog = @(Get-Content $script:AlertsP -Raw | ConvertFrom-Json) } catch {}
}
function Add-AlertLog {
    param([string]$Msg)
    $script:AlertLog += "$(Get-Date -Format s)  $Msg"
    if ($script:AlertLog.Count -gt 500) { $script:AlertLog = $script:AlertLog[-500..-1] }
    try { $script:AlertLog | ConvertTo-Json | Set-Content $script:AlertsP -Encoding UTF8 } catch {}
}

# Speed history (CSV)
function Add-History {
    param([double]$Dl)
    $row = [pscustomobject]@{ Timestamp=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Dl=[math]::Round($Dl,2) }
    try { $row | Export-Csv $script:HistoryP -NoTypeInformation -Append } catch {}
}

# MAC helpers
function Norm-Mac {
    param([string]$M)
    if (-not $M) { return $null }
    $c = ($M -replace '[^0-9A-Fa-f]','').ToUpperInvariant()
    if ($c.Length -ne 12 -or $c -eq 'FFFFFFFFFFFF' -or $c -eq '000000000000') { return $null }
    return ($c -replace '(.{2})(?=.)','$1:')
}
function Is-PrivateMac {
    param([string]$M)
    if ($M -match '^[0-9A-F]{2}') { return ($M[1] -in @('2','6','A','E')) }
    return $false
}

# ---------------------------------------------------------------------------
# Background device-discovery runspace
# DHCP UDP-67 sniff + ARP poll (3 s) + /24 ping sweep (20 s)
# ---------------------------------------------------------------------------
$script:EvQueue  = New-Object 'System.Collections.Concurrent.ConcurrentQueue[psobject]'
$script:StopDisc = New-Object System.Threading.ManualResetEventSlim -ArgumentList $false

$script:DiscRs = [runspacefactory]::CreateRunspace()
$script:DiscRs.Open()
$script:DiscRs.SessionStateProxy.SetVariable('Q',    $script:EvQueue)
$script:DiscRs.SessionStateProxy.SetVariable('Stop', $script:StopDisc)

$script:DiscPs = [powershell]::Create()
$script:DiscPs.Runspace = $script:DiscRs
[void]$script:DiscPs.AddScript({
    $udp = $null
    try {
        $udp = New-Object System.Net.Sockets.UdpClient
        $udp.Client.SetSocketOption([Net.Sockets.SocketOptionLevel]::Socket, [Net.Sockets.SocketOptionName]::ReuseAddress, $true)
        $udp.Client.Bind((New-Object Net.IPEndPoint([Net.IPAddress]::Any, 67)))
        $udp.Client.ReceiveTimeout = 400
    } catch { $udp = $null }

    $lastArp   = [datetime]::MinValue
    $lastSweep = [datetime]::MinValue

    while (-not $Stop.IsSet) {
        # 1. DHCP sniff
        if ($udp) {
            try {
                while ($udp.Available -gt 0) {
                    $ep  = New-Object Net.IPEndPoint([Net.IPAddress]::Any, 0)
                    $pkt = $udp.Receive([ref]$ep)
                    if ($pkt.Length -ge 240 -and $pkt[236] -eq 99 -and $pkt[237] -eq 130) {
                        $mac    = (($pkt[28..33] | ForEach-Object { $_.ToString('X2') }) -join ':')
                        $h      = $null; $rIp=$null; $vend=$null; $mt=0; $idx=240
                        while ($idx -lt $pkt.Length) {
                            $o = $pkt[$idx]
                            if ($o -eq 255) { break }
                            if ($o -eq 0)   { $idx++; continue }
                            if ($idx+1 -ge $pkt.Length) { break }
                            $len = $pkt[$idx+1]
                            if ($idx+2+$len -gt $pkt.Length) { break }
                            $v = $pkt[($idx+2)..($idx+1+$len)]
                            switch ($o) {
                                53 { if ($len -ge 1) { $mt   = $v[0] } }
                                12 { $h    = [Text.Encoding]::ASCII.GetString($v).Trim([char]0) }
                                50 { if ($len -eq 4) { $rIp  = ($v -join '.') } }
                                60 { $vend = [Text.Encoding]::ASCII.GetString($v).Trim([char]0) }
                            }
                            $idx += 2 + $len
                        }
                        $Q.Enqueue([pscustomobject]@{ Src='DHCP'; Mac=$mac; Ip=$rIp; Host=$h; Vendor=$vend; MsgType=$mt; At=(Get-Date) })
                    }
                }
            } catch {}
        }

        $now = Get-Date
        # 2. ARP poll every 3 s
        if (($now - $lastArp).TotalSeconds -ge 3) {
            $lastArp = $now
            try {
                arp -a 2>$null | ForEach-Object {
                    if ($_ -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F\-]{17})\s+(dynamic|static)') {
                        $Q.Enqueue([pscustomobject]@{ Src='ARP'; Mac=$Matches[2]; Ip=$Matches[1]; Host=$null; Vendor=$null; MsgType=0; At=$now })
                    }
                }
            } catch {}
        }

        # 3. /24 ping sweep every 20 s
        if (($now - $lastSweep).TotalSeconds -ge 20) {
            $lastSweep = $now
            try {
                $cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
                if ($cfg) {
                    $parts = (($cfg.IPv4Address | Select-Object -First 1).IPAddress).Split('.')
                    if ($parts.Length -eq 4) {
                        $pref  = "$($parts[0]).$($parts[1]).$($parts[2])"
                        $tasks = @()
                        1..254 | ForEach-Object {
                            $p = New-Object Net.NetworkInformation.Ping
                            $tasks += [pscustomobject]@{ P=$p; T=$p.SendPingAsync("$pref.$_", 300) }
                        }
                        [Threading.Tasks.Task]::WaitAll($tasks.T, 1000) | Out-Null
                        $tasks | ForEach-Object { $_.P.Dispose() }
                    }
                }
            } catch {}
        }

        Start-Sleep -Milliseconds 280
    }
    if ($udp) { $udp.Close() }
})
$script:DiscHandle = $script:DiscPs.BeginInvoke()

# ---------------------------------------------------------------------------
# Live state variables
# ---------------------------------------------------------------------------
$script:WifiSSID  = 'Scanning...'; $script:WifiBand='--'; $script:WifiCh='--'; $script:WifiSig=0
$script:WifiGwIp  = ''; $script:WifiLocalIp=''; $script:WifiIfIdx=0
$script:LiveRx    = 0.0; $script:LiveTx=0.0
$script:TrafficBuf= New-Object 'System.Collections.Generic.List[psobject]'  # {Rx,Tx}
$script:RouterMs  = '--'; $script:InetMs='--'
$script:SpeedText = 'Not tested'
$script:DnsState  = '--'; $script:DnsSummary='Checking...'
$script:LastAlert = [datetime]::MinValue
$script:LastSlow  = [datetime]::MinValue
$script:ConsecSlow= 0; $script:WasSlow=$false
$script:NextSpeed = (Get-Date).AddMinutes($script:Cfg.IntervalMin)
$script:LastDnsAt = [datetime]::MinValue
$script:NicPrev   = $null; $script:NicPrevTime=$null
$script:IsExpanded= $false
$script:DragOff   = $null

# Layout
$WW=360; $CH=215; $EH=530; $PAD=14; $CR=18

# ---------------------------------------------------------------------------
# Main form
# ---------------------------------------------------------------------------
$form = New-Object AmbaanForm
$form.FormBorderStyle = 'None'
$form.Size            = New-Object System.Drawing.Size($WW, $CH)
$form.BackColor       = $C.Bg
$form.ForeColor       = $C.Text
$form.TopMost         = $true
$form.ShowInTaskbar   = $false
$form.StartPosition   = 'Manual'

function Snap-Corner {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $x  = if ($script:Cfg.Corner.EndsWith('R'))  { $wa.Right - $form.Width - $PAD }  else { $wa.Left + $PAD }
    $y  = if ($script:Cfg.Corner.StartsWith('B')) { $wa.Bottom - $form.Height - $PAD } else { $wa.Top + $PAD }
    $form.Location = New-Object System.Drawing.Point($x, $y)
}

function Apply-Layout {
    Snap-Corner
    $form.ApplyRound($CR)
}

# Drag + snap-to-corner
function Attach-Drag {
    param($Ctrl)
    $Ctrl.Add_MouseDown({
        if ($_.Button -eq 'Left') { $script:DragOff = $_.Location }
    })
    $Ctrl.Add_MouseMove({
        if ($_.Button -eq 'Left' -and $null -ne $script:DragOff) {
            $cur = [System.Windows.Forms.Cursor]::Position
            $form.Location = New-Object System.Drawing.Point(($cur.X - $script:DragOff.X), ($cur.Y - $script:DragOff.Y))
        }
    })
    $Ctrl.Add_MouseUp({
        if ($null -ne $script:DragOff) {
            $script:DragOff = $null
            $wa  = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
            $cx  = $form.Left + $form.Width/2
            $cy  = $form.Top  + $form.Height/2
            $v   = if ($cy -ge ($wa.Top  + $wa.Height/2)) { 'B' } else { 'T' }
            $h   = if ($cx -ge ($wa.Left + $wa.Width/2))  { 'R' } else { 'L' }
            $script:Cfg.Corner = "$v$h"
            Save-Settings $script:Cfg
            Snap-Corner
        }
    })
}
Attach-Drag $form

# ---------------------------------------------------------------------------
# UI factory helpers
# ---------------------------------------------------------------------------
function MkLabel {
    param([string]$T='', [int]$X=0, [int]$Y=0, [int]$W=200, [int]$H=20,
          [System.Drawing.Color]$Fg, [System.Drawing.Font]$Fnt)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $T; $l.SetBounds($X, $Y, $W, $H)
    $l.ForeColor = if ($Fg) { $Fg } else { $C.Text }
    $l.Font      = if ($Fnt){ $Fnt}else { $FNorm }
    $l.BackColor = $C.Bg
    $form.Controls.Add($l)
    Attach-Drag $l
    return $l
}

function MkChip {
    param([string]$T='', [int]$X=0, [int]$Y=0, [int]$W=108, [int]$H=34)
    $p = New-Object System.Windows.Forms.Panel
    $p.BackColor = $C.Card; $p.SetBounds($X, $Y, $W, $H)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $T; $l.Dock = 'Fill'; $l.TextAlign = 'MiddleCenter'
    $l.ForeColor = $C.Text; $l.Font = $FBold
    $l.BackColor = [System.Drawing.Color]::Transparent
    $p.Controls.Add($l); $form.Controls.Add($p)
    return $l
}

function MkBtn {
    param([string]$T, [int]$X, [int]$Y, [int]$W=80, [int]$H=26,
          [System.Drawing.Color]$Bg, [System.Drawing.Color]$Fg,
          [scriptblock]$Click)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $T; $b.SetBounds($X, $Y, $W, $H)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0
    $b.BackColor = if ($Bg){ $Bg }else{ $C.Card }
    $b.ForeColor = if ($Fg){ $Fg }else{ $C.Text }
    $b.Font      = $FNorm; $b.Cursor = 'Hand'
    if ($Click) { $b.Add_Click($Click) }
    $form.Controls.Add($b)
    return $b
}

# ---------------------------------------------------------------------------
# Compact UI  (always visible)
# ---------------------------------------------------------------------------
# --- Row 0: title bar ---
$lblTitle  = MkLabel 'AMBAAN   Wi-Fi Guard' 12 8  220 24 $C.Teal $FTitle
$btnGear   = MkBtn  ([char]0x2699).ToString() 228 6 28 24 $C.Card $C.Text  { Show-Settings }   # gear
$btnSpeed  = MkBtn  ([char]0x26A1).ToString() 258 6 28 24 $C.Card $C.Blue  { Invoke-SpeedTest $true }  # lightning
$btnExpand = MkBtn  ([char]0x25BC).ToString() 288 6 26 24 $C.Card $C.Text  { Toggle-Expand }   # down triangle
$btnHide   = MkBtn  '_'                        316 6 16 24 $C.Card $C.Muted { $form.Hide() }   # hide to tray
$btnClose  = MkBtn  'X'                        334 6 20 24 $C.Card $C.Danger { Close-App }      # close

# --- Row 1: SSID + Signal ---
$lblSSID   = MkLabel 'Wi-Fi: Scanning...' 12 36 275 20 $C.Text $FBold
$lblSig    = MkLabel '0%' 290 32 62 28 $C.Teal $FBig
$lblSig.TextAlign = 'MiddleRight'
$lblBand   = MkLabel '-- / Ch --' 12 56 240 16 $C.Muted $FSmall

# --- Row 2: live traffic ---
$lblTraffic = MkLabel 'Down: 0.00   Up: 0.00 Mbps' 12 76 330 20 $C.Blue $FBold

# --- Row 3: chip strip ---
$chipRouter  = MkChip 'Router --ms'   12  104  110 32
$chipDevices = MkChip 'Unknown: 0'    128 104  110 32
$chipDns     = MkChip 'Shield: --'    244 104  110 32
$chipDns.ForeColor = $C.Warn

# --- Row 4: last-speed label ---
$lblSpeed  = MkLabel 'Last speed: not tested'  12 144 220 16 $C.Muted $FSmall

# --- Row 5: footer buttons ---
$btnFSpeed = MkBtn 'Speed test'  12 164 108 26 $C.Card $C.Text { Invoke-SpeedTest $true }
$btnFFull  = MkBtn 'Full test'  126 164 108 26 $C.Card $C.Text { Start-Analyzer }
$btnFDash  = MkBtn 'Dashboard' 240 164 108 26 $C.Card $C.Teal { Open-Dashboard }

# ---------------------------------------------------------------------------
# Expanded panel  (shown when expanded)
# ---------------------------------------------------------------------------
$pnlExp = New-Object System.Windows.Forms.Panel
$pnlExp.SetBounds(0, 215, $WW, 315)
$pnlExp.BackColor = $C.Bg
$pnlExp.Visible   = $false
$form.Controls.Add($pnlExp)

# -- Traffic graph --
$picGraph = New-Object System.Windows.Forms.PictureBox
$picGraph.SetBounds(10, 4, 340, 70)
$picGraph.BackColor = $C.Card
$picGraph.Add_Paint({
    $g = $_.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $pw = $picGraph.Width; $ph = $picGraph.Height
    $g.DrawString('Live Traffic (2 min)', $FSmall, (New-Object System.Drawing.SolidBrush($C.Muted)), 6, 4)
    $pts = @($script:TrafficBuf)
    if ($pts.Count -lt 2) { return }
    $mx = 1.0
    foreach ($pp in $pts) {
        if ($pp.Rx -gt $mx) { $mx = $pp.Rx }
        if ($pp.Tx -gt $mx) { $mx = $pp.Tx }
    }
    $rx = New-Object 'System.Drawing.PointF[]' $pts.Count
    $tx = New-Object 'System.Drawing.PointF[]' $pts.Count
    for ($i = 0; $i -lt $pts.Count; $i++) {
        $px = [float]($i / [math]::Max(1, $pts.Count-1) * ($pw-16) + 8)
        $rx[$i] = New-Object System.Drawing.PointF($px, [float]($ph-6-($pts[$i].Rx/$mx)*($ph-20)))
        $tx[$i] = New-Object System.Drawing.PointF($px, [float]($ph-6-($pts[$i].Tx/$mx)*($ph-20)))
    }
    $penT = New-Object System.Drawing.Pen($C.Teal, 2)
    $penB = New-Object System.Drawing.Pen($C.Blue, 2)
    $g.DrawLines($penT, $rx); $penT.Dispose()
    $g.DrawLines($penB, $tx); $penB.Dispose()
})
$pnlExp.Controls.Add($picGraph)

# -- Tiles row --
$lblTiles = New-Object System.Windows.Forms.Label
$lblTiles.SetBounds(10, 80, 340, 18)
$lblTiles.ForeColor = $C.Muted; $lblTiles.Font = $FSmall; $lblTiles.BackColor = $C.Bg
$lblTiles.Text = 'Net: -- ms  |  Router: -- ms  |  Online: --'
$pnlExp.Controls.Add($lblTiles)

# -- DNS Shield card --
$pnlDns = New-Object System.Windows.Forms.Panel
$pnlDns.SetBounds(10, 104, 340, 36); $pnlDns.BackColor = $C.Card
$lblDnsCard = New-Object System.Windows.Forms.Label
$lblDnsCard.SetBounds(8, 10, 230, 16)
$lblDnsCard.ForeColor = $C.Text; $lblDnsCard.Font = $FSmall
$lblDnsCard.BackColor = [System.Drawing.Color]::Transparent
$lblDnsCard.Text = 'DNS Shield: Checking...'
$btnDnsFix = New-Object System.Windows.Forms.Button
$btnDnsFix.Text = 'Fix it'; $btnDnsFix.SetBounds(252, 5, 80, 24)
$btnDnsFix.FlatStyle = 'Flat'; $btnDnsFix.FlatAppearance.BorderSize = 0
$btnDnsFix.BackColor = $C.Teal; $btnDnsFix.ForeColor = $C.Bg; $btnDnsFix.Font = $FSmall
$btnDnsFix.Add_Click({
    if (Get-Command Get-DnsShieldStatus -ErrorAction SilentlyContinue) {
        try {
            $fn = if ($script:DnsState -eq 'ON') { 'Reset' } else { 'Apply' }
            Invoke-ElevatedDnsChange -Action $fn -IfIndex $script:WifiIfIdx | Out-Null
            $script:LastDnsAt = [datetime]::MinValue
        } catch {
            [System.Windows.Forms.MessageBox]::Show("DNS change failed: $_", 'Ambaan', 'OK', 'Warning') | Out-Null
        }
    }
})
$pnlDns.Controls.AddRange(@($lblDnsCard, $btnDnsFix))
$pnlExp.Controls.Add($pnlDns)

# -- Device list header --
$lblDevHdr = New-Object System.Windows.Forms.Label
$lblDevHdr.Text = 'ST   IP Address        MAC                 Name / Hostname'
$lblDevHdr.SetBounds(10, 146, 340, 18)
$lblDevHdr.ForeColor = $C.Muted; $lblDevHdr.Font = $FSmall; $lblDevHdr.BackColor = $C.Card
$pnlExp.Controls.Add($lblDevHdr)

# -- Device list --
$lstDevices = New-Object System.Windows.Forms.ListBox
$lstDevices.SetBounds(10, 164, 340, 90)
$lstDevices.BackColor = $C.Card; $lstDevices.ForeColor = $C.Text
$lstDevices.BorderStyle = 'None'; $lstDevices.Font = $FMono
$lstDevices.Add_DoubleClick({
    if ($lstDevices.SelectedIndex -ge 0) {
        $line = $lstDevices.SelectedItem.ToString()
        # match MAC pattern XX:XX:XX:XX:XX:XX
        if ($line -match '[0-9A-F]{2}:[0-9A-F]{2}:[0-9A-F]{2}:[0-9A-F]{2}:[0-9A-F]{2}:[0-9A-F]{2}') {
            Show-NameDialog $Matches[0]
        }
    }
})
$pnlExp.Controls.Add($lstDevices)

# -- Recent alerts --
$lblAlertHdr = New-Object System.Windows.Forms.Label
$lblAlertHdr.Text = 'Recent Alerts'; $lblAlertHdr.SetBounds(10, 260, 120, 16)
$lblAlertHdr.ForeColor = $C.Muted; $lblAlertHdr.Font = $FSmall; $lblAlertHdr.BackColor = $C.Bg
$pnlExp.Controls.Add($lblAlertHdr)

$lbAlerts = New-Object System.Windows.Forms.ListBox
$lbAlerts.SetBounds(10, 278, 340, 54)
$lbAlerts.BackColor = $C.Card; $lbAlerts.ForeColor = $C.Blue
$lbAlerts.BorderStyle = 'None'; $lbAlerts.Font = $FSmall
$pnlExp.Controls.Add($lbAlerts)

# ---------------------------------------------------------------------------
# System tray icon
# ---------------------------------------------------------------------------
$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon    = [System.Drawing.SystemIcons]::Shield
$tray.Text    = 'Ambaan Wi-Fi Guard'
$tray.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
[void]$menu.Items.Add('Show / Hide  (Ctrl+Alt+W)',  $null, { $form.Toggle() })
[void]$menu.Items.Add('Speed Test',                 $null, { Invoke-SpeedTest $true })
[void]$menu.Items.Add('Full Test + Dashboard',      $null, { Start-Analyzer })
[void]$menu.Items.Add('-')

# System tray controls for character, silent mode, and animations
$miShowChar = New-Object System.Windows.Forms.ToolStripMenuItem('Show Assistant Character')
$miShowChar.CheckOnClick = $true
$miShowChar.Checked = [bool]$script:Cfg.ShowCharacter
$miShowChar.Add_Click({
    $script:Cfg.ShowCharacter = $miShowChar.Checked
    Save-Settings $script:Cfg
})
[void]$menu.Items.Add($miShowChar)

$miHideAnim = New-Object System.Windows.Forms.ToolStripMenuItem('Disable Animated Pop-ups')
$miHideAnim.CheckOnClick = $true
$miHideAnim.Checked = [bool]$script:Cfg.HideAnimation
$miHideAnim.Add_Click({
    $script:Cfg.HideAnimation = $miHideAnim.Checked
    Save-Settings $script:Cfg
})
[void]$menu.Items.Add($miHideAnim)

$miSilent = New-Object System.Windows.Forms.ToolStripMenuItem('Silent Background Monitoring')
$miSilent.CheckOnClick = $true
$miSilent.Checked = [bool]$script:Cfg.SilentMode
$miSilent.ToolTipText = 'Mutes normal speed popups; Security alerts stay enabled'
$miSilent.Add_Click({
    $script:Cfg.SilentMode = $miSilent.Checked
    Save-Settings $script:Cfg
    if ($script:Cfg.SilentMode) {
        $tray.ShowBalloonTip(3000, 'Ambaan Wi-Fi Guard', 'Silent monitoring enabled. Security alerts remain active.', 'Info')
    }
})
[void]$menu.Items.Add($miSilent)

[void]$menu.Items.Add('-')
[void]$menu.Items.Add('Settings...',                $null, { Show-Settings })
[void]$menu.Items.Add('Exit Ambaan',                $null, { Close-App })
$tray.ContextMenuStrip = $menu

$tray.Add_MouseClick({
    if ($_.Button -eq 'Left') { $form.Toggle() }
})
$tray.Add_MouseDoubleClick({
    $form.Toggle()
})

# Wire ToggleRequested (hotkey from WndProc)
$form.Add_ToggleRequested({ $form.Toggle() })

# ---------------------------------------------------------------------------
# Functions
# ---------------------------------------------------------------------------
function Toggle-Expand {
    $script:IsExpanded = -not $script:IsExpanded
    $pnlExp.Visible  = $script:IsExpanded
    $btnExpand.Text  = if ($script:IsExpanded) { [char]0x25B2 } else { [char]0x25BC }
    $form.Height     = if ($script:IsExpanded) { $EH } else { $CH }
    $form.ApplyRound($CR)
    Snap-Corner
}

function Close-App {
    $script:StopDisc.Set()
    $tray.Visible = $false
    $tray.Dispose()
    $menu.Dispose()
    $form.UnbindHotkey()
    $form.Close()
}

function Start-Analyzer {
    $ap = Join-Path $script:Root 'WiFiNetworkAnalyzerPro.ps1'
    if (Test-Path $ap) {
        Start-Process powershell.exe "-NoProfile -ExecutionPolicy Bypass -File `"$ap`""
    }
}

function Open-Dashboard {
    $rd = Join-Path $script:DataDir 'Reports'
    New-Item -ItemType Directory -Force -Path $rd | Out-Null
    $f2 = Get-ChildItem $rd -Filter 'WiFiDashboard-*.html' -ErrorAction SilentlyContinue |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f2) { Start-Process $f2.FullName } else { Start-Analyzer }
}

function Show-NameDialog {
    param([string]$Mac)
    if (-not $script:Devices.ContainsKey($Mac)) { return }
    $dev = $script:Devices[$Mac]
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Name Device'; $dlg.Size = New-Object System.Drawing.Size(320, 165)
    $dlg.StartPosition = 'CenterScreen'; $dlg.BackColor = $C.Bg; $dlg.ForeColor = $C.Text; $dlg.TopMost = $true
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "MAC: $Mac   IP: $($dev.Ip)`nHostname: $($dev.Host)"; $lbl.SetBounds(12,10,290,36)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = if ($dev.Name) { $dev.Name } else { $dev.Host }; $tb.SetBounds(12,52,290,24)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text='Save';   $ok.DialogResult='OK';     $ok.SetBounds(130,88,80,28)
    $ok.BackColor = $C.Teal; $ok.ForeColor = $C.Bg; $ok.FlatStyle = 'Flat'
    $ca = New-Object System.Windows.Forms.Button; $ca.Text='Cancel'; $ca.DialogResult='Cancel'; $ca.SetBounds(220,88,80,28)
    $ca.BackColor = $C.Card; $ca.FlatStyle = 'Flat'
    $dlg.Controls.AddRange(@($lbl, $tb, $ok, $ca)); $dlg.AcceptButton = $ok
    if ($dlg.ShowDialog() -eq 'OK' -and -not [string]::IsNullOrWhiteSpace($tb.Text)) {
        $dev.Name = $tb.Text.Trim(); Save-Devices
    }
    $dlg.Dispose()
}

# ---------------------------------------------------------------------------
# Alert popup (transparent window, bouncing GIF, voice)
# ---------------------------------------------------------------------------
function Show-Popup {
    param(
        [string]$Kind,     # new-device | slow-wifi | fast-wifi
        [string]$Title,
        [string]$Sub,
        [string]$Mac = '',
        [bool]$SecurityAlert = $false   # Security alerts always show even in SilentMode
    )
    $assets    = Resolve-Asset $script:Cfg.Character $Kind
    $silent    = [bool]$script:Cfg.SilentMode
    $showChar  = [bool]$script:Cfg.ShowCharacter
    $hideAnim  = [bool]$script:Cfg.HideAnimation

    # --- SILENT MODE: security alerts → tray balloon; speed alerts → suppressed ---
    if ($silent) {
        if ($SecurityAlert) {
            $icon = if ($Kind -eq 'fast-wifi') { 'Info' } else { 'Warning' }
            $tray.ShowBalloonTip(6000, "Ambaan: $Title", $Sub, $icon)
            Play-Voice $assets.Mp3
        }
        return
    }

    # --- POPUP WINDOW ---
    $showGif   = $showChar -and (-not $hideAnim)
    $popH      = if ($showGif) { 232 } else { 136 }
    $pop = New-Object System.Windows.Forms.Form
    $pop.FormBorderStyle = 'None'
    $pop.Size = New-Object System.Drawing.Size(300, $popH)
    $pop.BackColor = [System.Drawing.Color]::Magenta
    $pop.TransparencyKey = [System.Drawing.Color]::Magenta
    $pop.TopMost = $true; $pop.ShowInTaskbar = $false; $pop.StartPosition = 'Manual'
    $formL = $form.Left; $formT = $form.Top
    $pop.Location = New-Object System.Drawing.Point(([math]::Max(10,$formL+20)), ([math]::Max(10,$formT-($popH+8))))

    $pic = $null
    if ($showGif) {
        # GIF character (above the card) — hidden when ShowCharacter=false or HideAnimation=true
        $pic = New-Object System.Windows.Forms.PictureBox
        $pic.SetBounds(95, 0, 110, 110); $pic.SizeMode = 'Zoom'
        $pic.BackColor = [System.Drawing.Color]::Magenta
        if ($assets.Gif -and (Test-Path $assets.Gif)) {
            $pic.Image = [System.Drawing.Image]::FromFile($assets.Gif)
        }
        $pop.Controls.Add($pic)
    }

    # Dark card
    $card  = New-Object System.Windows.Forms.Panel
    $cardY = if ($showGif) { 96 } else { 0 }
    $card.BackColor = $C.Bg; $card.SetBounds(0, $cardY, 300, 136)
    $pop.Controls.Add($card)

    $pT = New-Object System.Windows.Forms.Label
    $pT.Text = $Title; $pT.SetBounds(12, 12, 276, 22)
    $pT.ForeColor = if ($Kind -eq 'fast-wifi') { $C.Teal } else { $C.Warn }
    $pT.Font = $FBold; $pT.BackColor = [System.Drawing.Color]::Transparent

    $pS = New-Object System.Windows.Forms.Label
    $pS.Text = $Sub; $pS.SetBounds(12, 38, 276, 42)
    $pS.ForeColor = $C.Text; $pS.Font = $FNorm
    $pS.BackColor = [System.Drawing.Color]::Transparent

    $b1 = New-Object System.Windows.Forms.Button
    $b1.FlatStyle = 'Flat'; $b1.FlatAppearance.BorderSize = 0
    $b1.BackColor = $C.Teal; $b1.ForeColor = $C.Bg; $b1.Font = $FNorm
    $b1.SetBounds(12, 90, 132, 30)

    $b2 = New-Object System.Windows.Forms.Button
    $b2.FlatStyle = 'Flat'; $b2.FlatAppearance.BorderSize = 0
    $b2.BackColor = $C.Card; $b2.ForeColor = $C.Text; $b2.Font = $FNorm
    $b2.SetBounds(156, 90, 132, 30)

    if ($Kind -eq 'new-device') {
        $b1.Text = "It's mine"; $b2.Text = 'Block...'
        $b1.Add_Click({ $pop.Close(); if ($Mac) { Show-NameDialog $Mac } })
        $b2.Add_Click({
            if ($Mac) { [System.Windows.Forms.Clipboard]::SetText($Mac) }
            [System.Windows.Forms.MessageBox]::Show(
                "MAC address $Mac copied.`nBlock this device in your router's admin panel (a PC cannot remove devices).",
                'Block Device', 'OK', 'Information'
            ) | Out-Null
            $pop.Close()
        })
    } else {
        $b1.Text = 'Full test'; $b2.Text = 'OK'
        $b1.Add_Click({ $pop.Close(); Start-Analyzer })
        $b2.Add_Click({ $pop.Close() })
    }

    $card.Controls.AddRange(@($pT, $pS, $b1, $b2))

    Play-Voice $assets.Mp3

    $ticks = 0
    $anim = New-Object System.Windows.Forms.Timer; $anim.Interval = 40
    $anim.Add_Tick({
        $ticks++
        if ($pic -ne $null) {
            $ei  = [int]($script:AudioSW.ElapsedMilliseconds / 40)
            $amp = if ($ei -lt $script:Envelope.Count) { [double]$script:Envelope[$ei] } else { 0.0 }
            $sz  = [int](110 * (1.0 + $amp * 0.14))
            $pic.SetBounds([int](150 - $sz/2), [int]([math]::Max(0, 10 - $amp*10)), $sz, $sz)
        }
        if ($ticks -ge 500) { $pop.Close() }   # auto-close after 20 s
    })
    $pop.Add_FormClosed({
        $anim.Stop(); $anim.Dispose()
        if ($pic -ne $null -and $pic.Image) { $pic.Image.Dispose() }
        $pop.Dispose()
    })
    $anim.Start(); $pop.Show()
}

# ---------------------------------------------------------------------------
# Speed test
# ---------------------------------------------------------------------------
function Invoke-SpeedTest {
    param([bool]$Manual = $false)
    $mbps = $null; $status = 'Failed'
    foreach ($bytes in @(5000000, 2000000)) {
        $curlArgs = @('-s','-S','-L','--max-time','18','-o','NUL','-w','%{http_code}|%{speed_download}')
        if ($script:WifiLocalIp) { $curlArgs += @('--interface', $script:WifiLocalIp) }
        $curlArgs += "https://speed.cloudflare.com/__down?bytes=$bytes"
        try {
            $out = & curl.exe @curlArgs 2>$null
            if ($out -match '^(\d+)\|([\d\.]+)$') {
                $code = [int]$Matches[1]; $bps = [double]$Matches[2]
                if ($code -eq 200 -and $bps -gt 0) {
                    $mbps   = [math]::Round(($bps*8)/1000000, 1)
                    $status = 'OK'; break
                }
                if ($code -eq 403) { $status = 'Refused' }
            }
        } catch {}
    }
    $script:SpeedText = if ($null -ne $mbps) { "$mbps Mbps" } else { $status }

    if ($Manual) {
        if ($null -ne $mbps) {
            $ev = if ($mbps -lt $script:Cfg.SlowMbps) { 'slow-wifi' } else { 'fast-wifi' }
            Show-Popup $ev "$mbps Mbps" "Slow <= $($script:Cfg.SlowMbps)  Good >= $($script:Cfg.GoodMbps) Mbps"
        } else {
            Show-Popup 'slow-wifi' "Speed test $status" 'Could not reach Cloudflare speed test.'
        }
        return
    }

    if ($null -eq $mbps) { return }

    if ($mbps -lt $script:Cfg.SlowMbps) {
        $script:ConsecSlow++
        if ($script:ConsecSlow -ge 2 -and ((Get-Date) - $script:LastSlow).TotalMinutes -ge 15) {
            $script:LastSlow = Get-Date; $script:WasSlow = $true
            Add-AlertLog "Slow Wi-Fi: $mbps Mbps"
            Show-Popup 'slow-wifi' "Slow Wi-Fi: $mbps Mbps" "Below your $($script:Cfg.SlowMbps) Mbps limit twice in a row."
        } elseif ($script:ConsecSlow -eq 1) {
            $script:NextSpeed = (Get-Date).AddSeconds(20)
        }
    } else {
        $script:ConsecSlow = 0
        if ($mbps -ge $script:Cfg.GoodMbps) {
            $today = (Get-Date).ToString('yyyy-MM-dd')
            $mode  = $script:Cfg.GoodAlertMode
            $ok    = ($mode -eq 'EveryTime') -or
                     ($mode -eq 'OncePerDay' -and ($script:Cfg.LastGoodDate -ne $today -or $script:WasSlow))
            if ($ok) {
                $script:Cfg.LastGoodDate = $today; Save-Settings $script:Cfg
                Add-AlertLog "Fast Wi-Fi: $mbps Mbps"
                Show-Popup 'fast-wifi' "Fast Wi-Fi: $mbps Mbps!" "At or above your $($script:Cfg.GoodMbps) Mbps target."
            }
        }
        $script:WasSlow = $false
    }
    Add-History $mbps
}

# ---------------------------------------------------------------------------
# Settings dialog
# ---------------------------------------------------------------------------
function Show-Settings {
    $sd = New-Object System.Windows.Forms.Form
    $sd.Text = 'Ambaan Settings'; $sd.Size = New-Object System.Drawing.Size(360, 560)
    $sd.StartPosition = 'CenterScreen'; $sd.BackColor = $C.Bg; $sd.ForeColor = $C.Text; $sd.TopMost = $true

    $ry = 10
    function AddRow {
        param([string]$Lbl, [System.Windows.Forms.Control]$Ctrl)
        $l = New-Object System.Windows.Forms.Label; $l.Text = $Lbl
        $l.SetBounds(14, $ry, 160, 22); $l.BackColor = $C.Bg; $sd.Controls.Add($l)
        $Ctrl.SetBounds(180, ($ry-2), 160, 24);  $sd.Controls.Add($Ctrl)
        $script:ry += 34
    }
    $script:ry = $ry

    $nSlow  = New-Object System.Windows.Forms.NumericUpDown;  $nSlow.Minimum=1;  $nSlow.Maximum=500;  $nSlow.Value=$script:Cfg.SlowMbps
    $nGood  = New-Object System.Windows.Forms.NumericUpDown;  $nGood.Minimum=2;  $nGood.Maximum=2000; $nGood.Value=$script:Cfg.GoodMbps
    $cGood  = New-Object System.Windows.Forms.ComboBox;       $cGood.DropDownStyle='DropDownList'; $cGood.Items.AddRange(@('OncePerDay','EveryTime','Off')); $cGood.SelectedItem=$script:Cfg.GoodAlertMode
    $cInt   = New-Object System.Windows.Forms.ComboBox;       $cInt.DropDownStyle='DropDownList';  $cInt.Items.AddRange(@('15','30','60','120'));            $cInt.SelectedItem="$($script:Cfg.IntervalMin)"
    $cChar  = New-Object System.Windows.Forms.ComboBox;       $cChar.DropDownStyle='DropDownList'; $cChar.Items.AddRange((Get-Characters));                  $cChar.SelectedItem=$script:Cfg.Character
    AddRow 'Slow limit (Mbps):'     $nSlow
    AddRow 'Good limit (Mbps):'     $nGood
    AddRow 'Good alert mode:'       $cGood
    AddRow 'Speed check (min):'     $cInt
    AddRow 'Alert character:'       $cChar

    $chkVoice = New-Object System.Windows.Forms.CheckBox; $chkVoice.Text='Voice alerts enabled';      $chkVoice.Checked=$script:Cfg.Voice
    $chkVoice.SetBounds(14,$script:ry,220,24);  $chkVoice.BackColor=$C.Bg;  $sd.Controls.Add($chkVoice);  $script:ry+=26

    $chkAuto  = New-Object System.Windows.Forms.CheckBox; $chkAuto.Text='Automatic speed tests';      $chkAuto.Checked=$script:Cfg.AutoSpeed
    $chkAuto.SetBounds(14,$script:ry,220,24);   $chkAuto.BackColor=$C.Bg;   $sd.Controls.Add($chkAuto);   $script:ry+=26

    $chkHide  = New-Object System.Windows.Forms.CheckBox; $chkHide.Text='Start hidden (tray only)';   $chkHide.Checked=$script:Cfg.StartHidden
    $chkHide.SetBounds(14,$script:ry,220,24);   $chkHide.BackColor=$C.Bg;   $sd.Controls.Add($chkHide);   $script:ry+=26

    $chkSW    = New-Object System.Windows.Forms.CheckBox; $chkSW.Text='Start with Windows (default: ON)'; $chkSW.Checked=$script:Cfg.StartWithWin
    $chkSW.SetBounds(14,$script:ry,260,24);     $chkSW.BackColor=$C.Bg;     $sd.Controls.Add($chkSW);     $script:ry+=26

    $chkShowChar = New-Object System.Windows.Forms.CheckBox; $chkShowChar.Text='Show assistant character'; $chkShowChar.Checked=[bool]$script:Cfg.ShowCharacter
    $chkShowChar.SetBounds(14,$script:ry,260,24); $chkShowChar.BackColor=$C.Bg; $sd.Controls.Add($chkShowChar); $script:ry+=26

    $chkNoAnim = New-Object System.Windows.Forms.CheckBox; $chkNoAnim.Text='Disable animated pop-ups'; $chkNoAnim.Checked=[bool]$script:Cfg.HideAnimation
    $chkNoAnim.SetBounds(14,$script:ry,260,24); $chkNoAnim.BackColor=$C.Bg; $sd.Controls.Add($chkNoAnim); $script:ry+=26

    $chkSilent = New-Object System.Windows.Forms.CheckBox; $chkSilent.Text='Silent monitoring (security alerts stay ON)'; $chkSilent.Checked=[bool]$script:Cfg.SilentMode
    $chkSilent.SetBounds(14,$script:ry,280,24); $chkSilent.BackColor=$C.Bg; $sd.Controls.Add($chkSilent); $script:ry+=34

    function SBtn {
        param([string]$T,[int]$Ox,[System.Drawing.Color]$Bg,[System.Drawing.Color]$Fg,[scriptblock]$A)
        $b = New-Object System.Windows.Forms.Button; $b.Text=$T
        $b.SetBounds($Ox,$script:ry,80,28); $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0
        $b.BackColor=$Bg; $b.ForeColor=$Fg; $b.Font=$FNorm
        $b.Add_Click($A); $sd.Controls.Add($b)
    }
    SBtn 'Preview' 14  $C.Card $C.Blue {
        $a = Resolve-Asset $cChar.SelectedItem 'new-device'; Play-Voice $a.Mp3
    }
    SBtn 'Reset'   102 $C.Card $C.Warn {
        $d = Get-Defaults
        $nSlow.Value=$d.SlowMbps; $nGood.Value=$d.GoodMbps; $cGood.SelectedItem=$d.GoodAlertMode
        $cInt.SelectedItem="$($d.IntervalMin)"; $cChar.SelectedItem=$d.Character
        $chkVoice.Checked=$d.Voice; $chkAuto.Checked=$d.AutoSpeed
        $chkHide.Checked=$d.StartHidden; $chkSW.Checked=$d.StartWithWin
        $chkShowChar.Checked=$d.ShowCharacter; $chkNoAnim.Checked=$d.HideAnimation; $chkSilent.Checked=$d.SilentMode
    }
    SBtn 'Save'    190 $C.Teal $C.Bg {
        if ([int]$nGood.Value -le [int]$nSlow.Value) {
            [System.Windows.Forms.MessageBox]::Show('Good limit must be higher than Slow limit.','Validation','OK','Warning') | Out-Null
            return
        }
        $script:Cfg.SlowMbps      = [int]$nSlow.Value
        $script:Cfg.GoodMbps      = [int]$nGood.Value
        $script:Cfg.GoodAlertMode = $cGood.SelectedItem
        $script:Cfg.IntervalMin   = [int]$cInt.SelectedItem
        $script:Cfg.Character     = $cChar.SelectedItem
        $script:Cfg.Voice         = $chkVoice.Checked
        $script:Cfg.AutoSpeed     = $chkAuto.Checked
        $script:Cfg.StartHidden   = $chkHide.Checked
        $script:Cfg.StartWithWin  = $chkSW.Checked
        $script:Cfg.ShowCharacter = $chkShowChar.Checked
        $script:Cfg.HideAnimation = $chkNoAnim.Checked
        $script:Cfg.SilentMode    = $chkSilent.Checked
        if ($miShowChar -ne $null) { $miShowChar.Checked = $script:Cfg.ShowCharacter }
        if ($miHideAnim -ne $null) { $miHideAnim.Checked = $script:Cfg.HideAnimation }
        if ($miSilent -ne $null)   { $miSilent.Checked   = $script:Cfg.SilentMode }
        Save-Settings $script:Cfg
        Sync-Startup $chkSW.Checked
        $script:NextSpeed = (Get-Date).AddMinutes($script:Cfg.IntervalMin)
        $sd.Close()
    }
    SBtn 'Cancel'  278 $C.Card $C.Text { $sd.Close() }

    $sd.ShowDialog() | Out-Null
    $sd.Dispose()
}

# ---------------------------------------------------------------------------
# Main 1-second UI timer
# ---------------------------------------------------------------------------
$timer = New-Object System.Windows.Forms.Timer; $timer.Interval = 1000
$timer.Add_Tick({
    $now = Get-Date

    # 1. Drain device discovery queue
    $ev = $null; $newDev = $null
    while ($script:EvQueue.TryDequeue([ref]$ev)) {
        $mac = Norm-Mac $ev.Mac
        if (-not $mac) { continue }
        $isNew = -not $script:Devices.ContainsKey($mac)
        $away  = 0.0
        if ($isNew) {
            $script:Devices[$mac] = [pscustomobject]@{
                Mac=$mac; Ip=$ev.Ip; Host=$ev.Host; Vendor=$ev.Vendor; Name=''
                Priv=(Is-PrivateMac $mac); FirstSeen=$ev.At; LastSeen=$ev.At; IsGw=$false
            }
        } else {
            $d = $script:Devices[$mac]
            try { $away = ($ev.At - $d.LastSeen).TotalMinutes } catch {}
            if ($ev.Ip)   { $d.Ip   = $ev.Ip }
            if ($ev.Host) { $d.Host = $ev.Host }
            $d.LastSeen = $ev.At
        }
        $d = $script:Devices[$mac]
        if ($d.Ip -and $d.Ip -eq $script:WifiGwIp -and -not $d.Name) { $d.Name='Router'; $d.IsGw=$true }
        if (-not $d.Name -and -not $d.IsGw -and ($isNew -or $away -ge 5.0)) { $newDev = $d }
    }

    if ($null -ne $newDev -and ($now - $script:LastAlert).TotalSeconds -ge 10) {
        $script:LastAlert = $now; Save-Devices
        $t2  = if ($newDev.FirstSeen -eq $newDev.LastSeen) { 'New device on your Wi-Fi!' } else { 'Unknown device is back!' }
        $sub = "$($newDev.Ip)   " + $(if ($newDev.Host) { "Calls itself: $($newDev.Host)" } else { 'No announced name' })
        Add-AlertLog "New device: $($newDev.Ip)  $($newDev.Mac)"
        Show-Popup 'new-device' $t2 $sub $newDev.Mac -SecurityAlert $true
    }

    # 2. Wi-Fi details + live NIC traffic
    try {
        $raw = netsh wlan show interfaces 2>$null
        foreach ($l in $raw) {
            if ($l -match '^\s*SSID\s*:\s*(.+)$' -and $l -notmatch 'BSSID') { $script:WifiSSID = $Matches[1].Trim() }
            elseif ($l -match '^\s*Band\s*:\s*(.+)$')    { $script:WifiBand = $Matches[1].Trim() }
            elseif ($l -match '^\s*Channel\s*:\s*(.+)$') { $script:WifiCh   = $Matches[1].Trim() }
            elseif ($l -match '^\s*Signal\s*:\s*(\d+)%') { $script:WifiSig  = [int]$Matches[1] }
        }
        $cfg2 = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway -ne $null -and $_.NetAdapter.Status -eq 'Up' } | Select-Object -First 1
        if ($cfg2) {
            $script:WifiLocalIp = ($cfg2.IPv4Address     | Select-Object -First 1).IPAddress
            $script:WifiGwIp    = ($cfg2.IPv4DefaultGateway | Select-Object -First 1).NextHop
            $script:WifiIfIdx   = $cfg2.InterfaceIndex
        }
        $nic = [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
               Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -match 'Wireless80211|Ethernet' } |
               Select-Object -First 1
        if ($nic) {
            $st = $nic.GetIPv4Statistics()
            if ($null -ne $script:NicPrev) {
                $dt = ($now - $script:NicPrevTime).TotalSeconds
                if ($dt -gt 0.1) {
                    $script:LiveRx = [math]::Max(0, [math]::Round((($st.BytesReceived - $script:NicPrev.Rx)*8)/($dt*1000000), 2))
                    $script:LiveTx = [math]::Max(0, [math]::Round((($st.BytesSent     - $script:NicPrev.Tx)*8)/($dt*1000000), 2))
                    $script:TrafficBuf.Add([pscustomobject]@{ Rx=$script:LiveRx; Tx=$script:LiveTx })
                    if ($script:TrafficBuf.Count -gt 120) { $script:TrafficBuf.RemoveAt(0) }
                }
            }
            $script:NicPrev     = @{ Rx=$st.BytesReceived; Tx=$st.BytesSent }
            $script:NicPrevTime = $now
        }
    } catch {}

    # 3. Ping every 5 s
    if ($now.Second % 5 -eq 0) {
        try {
            $pg = New-Object System.Net.NetworkInformation.Ping
            if ($script:WifiGwIp) {
                $r  = $pg.Send($script:WifiGwIp, 800)
                $script:RouterMs = if ($r.Status -eq 'Success') { $r.RoundtripTime } else { '--' }
            }
            $r2 = $pg.Send('1.1.1.1', 800)
            $script:InetMs = if ($r2.Status -eq 'Success') { $r2.RoundtripTime } else { '--' }
            $pg.Dispose()
        } catch {}
    }

    # 4. DNS Shield every 10 min
    if (($now - $script:LastDnsAt).TotalMinutes -ge 10 -and (Get-Command Get-DnsShieldStatus -ErrorAction SilentlyContinue)) {
        $prev = $script:DnsState
        $st2  = Get-DnsShieldStatus -SkipLiveQuery
        $script:DnsState   = $st2.State
        $script:DnsSummary = $st2.Summary
        $script:LastDnsAt  = $now
        if ($prev -eq 'ON' -and $st2.State -eq 'OFF') {
            # DNS Shield turned OFF is always a security alert — tray balloon regardless of SilentMode
            $tray.ShowBalloonTip(8000, 'Ambaan DNS Shield', 'Scam/malware filter turned OFF! Click to open settings.', 'Warning')
        }
    }

    # 5. Auto speed test
    if ($script:Cfg.AutoSpeed -and $now -ge $script:NextSpeed) {
        $script:NextSpeed = $now.AddMinutes($script:Cfg.IntervalMin)
        Invoke-SpeedTest $false
    }

    # 6. Update compact UI
    $lblSSID.Text    = "Wi-Fi: $($script:WifiSSID)"
    $lblBand.Text    = "$($script:WifiBand) / Ch $($script:WifiCh)"
    $lblSig.Text     = "$($script:WifiSig)%"
    $lblTraffic.Text = "Down: $($script:LiveRx)   Up: $($script:LiveTx) Mbps"
    $lblSpeed.Text   = "Last speed: $($script:SpeedText)"

    $onlineCnt=0; $unknownCnt=0; $devLines=@()
    foreach ($d in $script:Devices.Values) {
        $isOn = (($now - $d.LastSeen).TotalSeconds -le 50)
        if ($isOn) { $onlineCnt++ }
        $noName = ([string]::IsNullOrWhiteSpace($d.Name) -and -not $d.IsGw)
        if ($noName) { $unknownCnt++ }
        $st3 = if ($isOn) { 'ON ' } else { '   ' }
        $nm  = if ($d.Name) { $d.Name } elseif ($d.Host) { "?$($d.Host)" } else { 'Unknown' }
        $pv  = if ($d.Priv) { '[p]' } else { '   ' }
        $ip  = if ($d.Ip)   { $d.Ip.PadRight(16) } else { ''.PadRight(16) }
        $devLines += "$st3 $ip $($d.Mac) $pv $nm"
    }

    $chipRouter.Text  = "Router: $($script:RouterMs) ms"
    $chipDevices.Text = "Unknown: $unknownCnt"
    $chipDns.Text     = "Shield: $($script:DnsState)"
    $chipDns.ForeColor = if ($script:DnsState -eq 'ON') { $C.Teal } else { $C.Warn }

    # 7. Update expanded panel (only when visible)
    if ($script:IsExpanded) {
        $picGraph.Invalidate()
        $lblTiles.Text   = "Net: $($script:InetMs) ms  |  Router: $($script:RouterMs) ms  |  Online: $onlineCnt"
        $lblDnsCard.Text = $script:DnsSummary
        $btnDnsFix.Text  = if ($script:DnsState -eq 'ON') { 'Revert' } else { 'Fix it' }

        $lstDevices.BeginUpdate()
        $lstDevices.Items.Clear()
        foreach ($line in $devLines) { [void]$lstDevices.Items.Add($line) }
        $lstDevices.EndUpdate()

        $lbAlerts.BeginUpdate()
        $lbAlerts.Items.Clear()
        $alertSlice = if ($script:AlertLog.Count -gt 0) { $script:AlertLog[-([math]::Min(5,$script:AlertLog.Count))..-1] } else { @() }
        foreach ($al in $alertSlice) { [void]$lbAlerts.Items.Add($al) }
        $lbAlerts.EndUpdate()
    }
})

# ---------------------------------------------------------------------------
# Form close: cleanup
# ---------------------------------------------------------------------------
$form.Add_FormClosed({
    $timer.Stop()
    Save-Settings $script:Cfg; Save-Devices
    $script:StopDisc.Set()
    $script:DiscPs.Dispose()
    $script:DiscRs.Dispose()
    if ($script:Owned) { $script:Mutex.ReleaseMutex() }
    $script:Mutex.Dispose()
    Write-Log 'Ambaan closed'
})

$form.Add_HandleCreated({ $form.BindHotkey() })

# ---------------------------------------------------------------------------
# Startup hotkey message filter
# ---------------------------------------------------------------------------
# Hotkey is handled via form.WndProc -> ToggleRequested event (see AmbaanForm above)
# No additional message filter needed - form.BindHotkey() registers it in HandleCreated

# ---------------------------------------------------------------------------
# First-run startup shortcut (default ON) + balloon tip
# ---------------------------------------------------------------------------
Sync-Startup $script:Cfg.StartWithWin

# Always inform user on launch via tray balloon
$tray.ShowBalloonTip(4000, 'Ambaan Wi-Fi Guard Active',
    'Ambaan is protecting your Wi-Fi! Press Ctrl+Alt+W or click the tray icon to show/hide the widget.',
    'Info')
if (-not $script:Cfg.StartNotified) {
    $script:Cfg.StartNotified = $true
    Save-Settings $script:Cfg
}

# ---------------------------------------------------------------------------
# Start
# ---------------------------------------------------------------------------
Apply-Layout
$timer.Start()

# Decide whether to show or start hidden
$startHidden = $script:Cfg.StartHidden -or $AtLogin -or $StartHidden
if (-not $startHidden) {
    $form.Show()
} else {
    # Start hidden - widget only appears via tray click / Ctrl+Alt+W
    Write-Log 'Started hidden in tray'
}

Write-Log 'Ambaan v3.1 started'
[System.Windows.Forms.Application]::Run()
