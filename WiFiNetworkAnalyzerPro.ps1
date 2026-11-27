<#
.SYNOPSIS
    Ambaan Wi-Fi Guard - Full Wi-Fi Network Analyzer & HTML Dashboard
.DESCRIPTION
    Measures download/upload speed (Cloudflare), internet & router latency/packet loss,
    Wi-Fi radio/signal/RSSI/band/channel/link rate, DNS lookup time, DNS Shield status,
    and traceroute. Saves history to MonitorData\History\NetworkHistory.csv and generates
    a self-contained HTML dashboard with 24H / 7D / 30D charts.
#>
param(
    [switch]$NoOpen,
    [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$dataRoot  = Join-Path $scriptDir 'MonitorData'
$histDir   = Join-Path $dataRoot 'History'
$repDir    = Join-Path $dataRoot 'Reports'
New-Item -ItemType Directory -Force -Path $histDir, $repDir | Out-Null

$netSafetyPath = Join-Path $scriptDir 'NetSafety.ps1'
if (Test-Path $netSafetyPath) {
    . $netSafetyPath
}

function Write-Info {
    param([string]$Msg)
    if (-not $Quiet) { Write-Host $Msg }
}

function Get-ActiveWifiDetails {
    $info = [ordered]@{
        SSID          = 'Not Connected'
        RadioType     = 'Unknown'
        Band          = 'Unknown'
        Channel       = 'Unknown'
        SignalPct     = 0
        RssiDbm       = $null
        RxRateMbps    = 0
        TxRateMbps    = 0
        AdapterIp     = $null
        GatewayIp     = $null
        InterfaceName = $null
    }

    try {
        $raw = netsh wlan show interfaces 2>$null
        foreach ($line in $raw) {
            if ($line -match '^\s*Name\s*:\s*(.+)$')               { $info.InterfaceName = $Matches[1].Trim() }
            elseif ($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID') { $info.SSID = $Matches[1].Trim() }
            elseif ($line -match '^\s*Radio type\s*:\s*(.+)$')     { $info.RadioType = $Matches[1].Trim() }
            elseif ($line -match '^\s*Band\s*:\s*(.+)$')           { $info.Band = $Matches[1].Trim() }
            elseif ($line -match '^\s*Channel\s*:\s*(.+)$')        { $info.Channel = $Matches[1].Trim() }
            elseif ($line -match '^\s*Signal\s*:\s*(\d+)%')        { $info.SignalPct = [int]$Matches[1] }
            elseif ($line -match '^\s*Rssi\s*:\s*(-?\d+)')         { $info.RssiDbm = [int]$Matches[1] }
            elseif ($line -match '^\s*Receive rate \(Mbps\)\s*:\s*([\d\.]+)')  { $info.RxRateMbps = [double]$Matches[1] }
            elseif ($line -match '^\s*Transmit rate \(Mbps\)\s*:\s*([\d\.]+)') { $info.TxRateMbps = [double]$Matches[1] }
        }
        if ($null -eq $info.RssiDbm -and $info.SignalPct -gt 0) {
            $info.RssiDbm = [int](($info.SignalPct / 2) - 100)
        }
        if ($info.Band -eq 'Unknown' -and $info.Channel -match '^\d+$') {
            $ch = [int]$info.Channel
            $info.Band = if ($ch -le 14) { '2.4 GHz' } elseif ($ch -le 177) { '5 GHz' } else { '6 GHz' }
        }
    } catch { }

    try {
        $cfg = Get-NetIPConfiguration | Where-Object {
            $_.IPv4DefaultGateway -ne $null -and $_.NetAdapter.Status -eq 'Up'
        } | Sort-Object { if ($_.InterfaceAlias -match 'Wi-Fi|Wireless|WLAN') { 0 } else { 1 } } | Select-Object -First 1
        if ($cfg) {
            $info.AdapterIp = ($cfg.IPv4Address | Select-Object -First 1).IPAddress
            $info.GatewayIp = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop
            if (-not $info.InterfaceName) { $info.InterfaceName = $cfg.InterfaceAlias }
        }
    } catch { }

    return [pscustomobject]$info
}

function Measure-PingStats {
    param(
        [string]$Target,
        [int]$Count = 6
    )
    if ([string]::IsNullOrWhiteSpace($Target)) {
        return [pscustomobject]@{ AvgMs = $null; MinMs = $null; MaxMs = $null; LossPct = 100 }
    }
    $times = @()
    $lost = 0
    $ping = New-Object System.Net.NetworkInformation.Ping
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $reply = $ping.Send($Target, 1500)
            if ($reply.Status -eq 'Success') {
                $times += [double]$reply.RoundtripTime
            } else {
                $lost++
            }
        } catch {
            $lost++
        }
    }
    $ping.Dispose()
    $lossPct = [math]::Round(($lost / $Count) * 100, 1)
    if ($times.Count -eq 0) {
        return [pscustomobject]@{ AvgMs = $null; MinMs = $null; MaxMs = $null; LossPct = $lossPct }
    }
    $m = $times | Measure-Object -Average -Minimum -Maximum
    return [pscustomobject]@{
        AvgMs   = [math]::Round($m.Average, 1)
        MinMs   = [math]::Round($m.Minimum, 1)
        MaxMs   = [math]::Round($m.Maximum, 1)
        LossPct = $lossPct
    }
}

function Measure-CloudflareSpeed {
    param(
        [string]$BindIp
    )
    $sizes = @(25000000, 10000000, 5000000, 2000000)
    $dlMbps = $null
    $dlStatus = 'Failed'

    foreach ($bytes in $sizes) {
        $argsList = @('-s', '-S', '-L', '--max-time', '20', '-o', 'NUL', '-w', '%{http_code}|%{speed_download}')
        if (-not [string]::IsNullOrWhiteSpace($BindIp)) {
            $argsList += @('--interface', $BindIp)
        }
        $argsList += "https://speed.cloudflare.com/__down?bytes=$bytes"
        try {
            $out = & curl.exe @argsList 2>$null
            if ($out -match '^(\d+)\|([\d\.]+)$') {
                $code = [int]$Matches[1]
                $bps  = [double]$Matches[2]
                if ($code -eq 200 -and $bps -gt 0) {
                    $dlMbps = [math]::Round(($bps * 8) / 1000000, 2)
                    $dlStatus = 'OK'
                    break
                } elseif ($code -eq 403) {
                    $dlStatus = 'Refused'
                    continue
                }
            }
        } catch { }
    }

    # Upload test (2 MB payload)
    $ulMbps = $null
    $tmpFile = [System.IO.Path]::GetTempFileName()
    try {
        $buf = New-Object byte[] 2000000
        (New-Object System.Random).NextBytes($buf)
        [System.IO.File]::WriteAllBytes($tmpFile, $buf)

        $ulArgs = @('-s', '-S', '--max-time', '20', '-o', 'NUL', '-w', '%{http_code}|%{speed_upload}', '--data-binary', "@$tmpFile")
        if (-not [string]::IsNullOrWhiteSpace($BindIp)) {
            $ulArgs += @('--interface', $BindIp)
        }
        $ulArgs += 'https://speed.cloudflare.com/__up'
        $ulOut = & curl.exe @ulArgs 2>$null
        if ($ulOut -match '^(\d+)\|([\d\.]+)$') {
            $code = [int]$Matches[1]
            $bps  = [double]$Matches[2]
            if ($code -eq 200 -and $bps -gt 0) {
                $ulMbps = [math]::Round(($bps * 8) / 1000000, 2)
            }
        }
    } catch { }
    finally {
        Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue
    }

    return [pscustomobject]@{
        DownloadMbps = $dlMbps
        UploadMbps   = $ulMbps
        Status       = $dlStatus
    }
}

Write-Info 'Ambaan Wi-Fi Analyzer: collecting Wi-Fi & network metrics...'
$wifi = Get-ActiveWifiDetails

Write-Info 'Measuring router & internet latency...'
$routerPing = Measure-PingStats -Target $wifi.GatewayIp -Count 8
$cfPing     = Measure-PingStats -Target '1.1.1.1' -Count 6
$googlePing = Measure-PingStats -Target '8.8.8.8' -Count 6

Write-Info 'Running Cloudflare download & upload speed test...'
$speed = Measure-CloudflareSpeed -BindIp $wifi.AdapterIp

Write-Info 'Checking DNS lookup & DNS Shield...'
$dnsLookupMs = $null
try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $null = Resolve-DnsName -Name 'example.com' -DnsOnly -QuickTimeout -ErrorAction Stop
    $sw.Stop()
    $dnsLookupMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
} catch { }

$dnsShield = if (Get-Command Get-DnsShieldStatus -ErrorAction SilentlyContinue) {
    Get-DnsShieldStatus
} else {
    [pscustomobject]@{ State = 'UNKNOWN'; Summary = 'NetSafety.ps1 not loaded'; Servers = @() }
}

Write-Info 'Running short traceroute (router IP masked)...'
$traceLines = @()
try {
    $rawTrace = tracert -d -h 8 -w 1000 1.1.1.1 2>$null
    foreach ($l in $rawTrace) {
        $line = $l.ToString().TrimEnd()
        if ($wifi.GatewayIp -and $line.Contains($wifi.GatewayIp)) {
            $line = $line.Replace($wifi.GatewayIp, '[Router Gateway (hidden)]')
        }
        if ($line) { $traceLines += $line }
    }
} catch { }

# Append to NetworkHistory.csv
$now = Get-Date
$csvPath = Join-Path $histDir 'NetworkHistory.csv'
$rowObj = [pscustomobject]@{
    Timestamp    = $now.ToString('yyyy-MM-dd HH:mm:ss')
    SSID         = $wifi.SSID
    SignalPct    = $wifi.SignalPct
    RssiDbm      = $wifi.RssiDbm
    Band         = $wifi.Band
    Channel      = $wifi.Channel
    LinkRxMbps   = $wifi.RxRateMbps
    DownloadMbps = if ($null -ne $speed.DownloadMbps) { $speed.DownloadMbps } else { '' }
    UploadMbps   = if ($null -ne $speed.UploadMbps) { $speed.UploadMbps } else { '' }
    RouterPingMs = if ($null -ne $routerPing.AvgMs) { $routerPing.AvgMs } else { '' }
    RouterLoss   = $routerPing.LossPct
    CfPingMs     = if ($null -ne $cfPing.AvgMs) { $cfPing.AvgMs } else { '' }
    GooglePingMs = if ($null -ne $googlePing.AvgMs) { $googlePing.AvgMs } else { '' }
    DnsLookupMs  = if ($null -ne $dnsLookupMs) { $dnsLookupMs } else { '' }
    DnsShield    = $dnsShield.State
}
$rowObj | Export-Csv -Path $csvPath -Append -NoTypeInformation -Encoding UTF8

# Load history for charts
$history = @()
if (Test-Path $csvPath) {
    $history = @(Import-Csv -Path $csvPath)
}

# Build diagnostics & bottleneck assessment
$diagRows = @()
function Add-Diag {
    param([string]$Check, [string]$Value, [string]$Badge, [string]$Note)
    $script:diagRows += [pscustomobject]@{ Check = $Check; Value = $Value; Badge = $Badge; Note = $Note }
}

$sigBadge = if ($wifi.SignalPct -ge 70) { 'PASS' } elseif ($wifi.SignalPct -ge 45) { 'INFO' } else { 'WARN' }
Add-Diag 'Wi-Fi Signal' "$($wifi.SignalPct)% ($($wifi.RssiDbm) dBm)" $sigBadge "$($wifi.Band) · Ch $($wifi.Channel) · $($wifi.RadioType)"

$dlVal = if ($null -ne $speed.DownloadMbps) { "$($speed.DownloadMbps) Mbps" } else { $speed.Status }
$dlBadge = if ($null -eq $speed.DownloadMbps) { 'WARN' } elseif ($speed.DownloadMbps -ge 50) { 'PASS' } elseif ($speed.DownloadMbps -ge 10) { 'INFO' } else { 'WARN' }
Add-Diag 'Download Speed' $dlVal $dlBadge 'Cloudflare CDN test'

$ulVal = if ($null -ne $speed.UploadMbps) { "$($speed.UploadMbps) Mbps" } else { 'Unavailable' }
$ulBadge = if ($null -eq $speed.UploadMbps) { 'INFO' } elseif ($speed.UploadMbps -ge 10) { 'PASS' } else { 'INFO' }
Add-Diag 'Upload Speed' $ulVal $ulBadge 'Cloudflare upload test'

$rPingVal = if ($null -ne $routerPing.AvgMs) { "$($routerPing.AvgMs) ms ($($routerPing.LossPct)% loss)" } else { 'No reply' }
$rBadge = if ($null -eq $routerPing.AvgMs -or $routerPing.LossPct -gt 5 -or $routerPing.AvgMs -gt 20) { 'WARN' } else { 'PASS' }
Add-Diag 'Router Latency' $rPingVal $rBadge 'Gateway address hidden for privacy'

$iPingVal = if ($null -ne $cfPing.AvgMs) { "1.1.1.1: $($cfPing.AvgMs) ms | 8.8.8.8: $($googlePing.AvgMs) ms" } else { 'Unreachable' }
$iBadge = if ($null -eq $cfPing.AvgMs -or $cfPing.AvgMs -gt 80) { 'WARN' } elseif ($cfPing.AvgMs -le 35) { 'PASS' } else { 'INFO' }
Add-Diag 'Internet Latency' $iPingVal $iBadge 'Public DNS ICMP ping'

$dnsVal = if ($null -ne $dnsLookupMs) { "$dnsLookupMs ms ($($dnsShield.State))" } else { "Failed ($($dnsShield.State))" }
$dnsBadge = if ($dnsShield.State -eq 'ON') { 'PASS' } elseif ($dnsShield.State -eq 'PARTIAL') { 'INFO' } else { 'WARN' }
Add-Diag 'DNS Shield & Lookup' $dnsVal $dnsBadge $dnsShield.Summary

# Bottleneck assessment
$bottleneck = 'Everything looks healthy across Wi-Fi link, router, and internet.'
if ($wifi.SignalPct -lt 45 -or ($routerPing.AvgMs -gt 20) -or ($routerPing.LossPct -gt 2)) {
    $bottleneck = 'Likely local Wi-Fi / router bottleneck: weak signal or high/lossy ping to your router. Try moving closer to the router or switching to 5 GHz.'
} elseif ($null -ne $speed.DownloadMbps -and $speed.DownloadMbps -lt 15 -and $wifi.RxRateMbps -ge 100) {
    $bottleneck = 'Likely ISP / upstream bottleneck: your local Wi-Fi link rate is strong, but internet throughput is low.'
} elseif ($dnsShield.State -eq 'OFF') {
    $bottleneck = 'Connection is working, but DNS Shield is OFF. Enable Cloudflare 1.1.1.2 in the widget to block known scam/malware domains.'
}

# Serialize history JSON for the HTML dashboard
$chartJson = ($history | ForEach-Object {
    @{
        t  = $_.Timestamp
        dl = if ($_.DownloadMbps -ne '') { [double]$_.DownloadMbps } else { $null }
        ul = if ($_.UploadMbps -ne '') { [double]$_.UploadMbps } else { $null }
        rp = if ($_.RouterPingMs -ne '') { [double]$_.RouterPingMs } else { $null }
        ip = if ($_.CfPingMs -ne '') { [double]$_.CfPingMs } else { $null }
    }
} | ConvertTo-Json -Compress)
if (-not $chartJson.StartsWith('[')) { $chartJson = "[$chartJson]" }

$stamp = $now.ToString('yyyyMMdd-HHmmss')
$htmlPath = Join-Path $repDir "WiFiDashboard-$stamp.html"
$txtPath  = Join-Path $repDir "WiFiReport-$stamp.txt"

$diagHtml = ($diagRows | ForEach-Object {
    $cls = $_.Badge.ToLowerInvariant()
    "<tr><td><strong>$([System.Net.WebUtility]::HtmlEncode($_.Check))</strong></td><td>$([System.Net.WebUtility]::HtmlEncode($_.Value))</td><td><span class='badge $cls'>$($_.Badge)</span></td><td>$([System.Net.WebUtility]::HtmlEncode($_.Note))</td></tr>"
}) -join "`n"

$traceHtml = [System.Net.WebUtility]::HtmlEncode(($traceLines -join "`n"))

$html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Ambaan Wi-Fi Guard · Dashboard ($stamp)</title>
<style>
  :root { --bg:#0b1117; --card:#131b24; --border:#233040; --text:#e6edf3; --muted:#8b9bb0; --accent:#2dd4bf; --blue:#38bdf8; --warn:#f59e0b; --pass:#22c55e; --bad:#ef4444; }
  * { box-sizing:border-box; }
  body { margin:0; font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif; background:var(--bg); color:var(--text); padding:24px; }
  .wrap { max-width:1080px; margin:0 auto; }
  header { display:flex; flex-wrap:wrap; justify-content:space-between; align-items:center; gap:12px; margin-bottom:20px; }
  h1 { margin:0; font-size:22px; }
  .sub { color:var(--muted); font-size:13px; }
  .grid { display:grid; grid-template-columns:repeat(auto-fit,minmax(170px,1fr)); gap:12px; margin-bottom:18px; }
  .card { background:var(--card); border:1px solid var(--border); border-radius:12px; padding:14px 16px; }
  .label { color:var(--muted); font-size:12px; margin-bottom:6px; }
  .val { font-size:22px; font-weight:700; color:var(--accent); }
  .val.blue { color:var(--blue); }
  .banner { background:rgba(45,212,191,0.08); border:1px solid rgba(45,212,191,0.3); border-radius:12px; padding:14px 16px; margin-bottom:18px; font-size:14px; }
  .tabs { display:flex; gap:8px; margin-bottom:12px; }
  .tab { background:#1a2430; color:var(--text); border:1px solid var(--border); border-radius:8px; padding:6px 14px; cursor:pointer; font-size:13px; }
  .tab.active { background:var(--accent); color:#071214; font-weight:600; border-color:var(--accent); }
  .charts { display:grid; grid-template-columns:1fr 1fr; gap:14px; margin-bottom:18px; }
  @media (max-width:800px) { .charts { grid-template-columns:1fr; } }
  canvas { width:100%; height:210px; display:block; }
  table { width:100%; border-collapse:collapse; font-size:13px; }
  th, td { text-align:left; padding:10px 12px; border-bottom:1px solid var(--border); }
  th { color:var(--muted); font-weight:600; }
  .badge { display:inline-block; padding:2px 8px; border-radius:999px; font-size:11px; font-weight:700; }
  .badge.pass { background:rgba(34,197,94,0.15); color:var(--pass); }
  .badge.info { background:rgba(56,189,248,0.15); color:var(--blue); }
  .badge.warn { background:rgba(245,158,11,0.15); color:var(--warn); }
  pre { background:#090d12; border:1px solid var(--border); border-radius:10px; padding:12px; overflow:auto; font-size:12px; color:#b8c7d9; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>Ambaan Wi-Fi Guard · Full Report</h1>
      <div class="sub">SSID: $([System.Net.WebUtility]::HtmlEncode($wifi.SSID)) · $($now.ToString('dd MMM yyyy, HH:mm:ss')) · Local-only report</div>
    </div>
  </header>

  <div class="grid">
    <div class="card"><div class="label">Download</div><div class="val">$dlVal</div></div>
    <div class="card"><div class="label">Upload</div><div class="val blue">$ulVal</div></div>
    <div class="card"><div class="label">Wi-Fi Signal</div><div class="val">$($wifi.SignalPct)%</div></div>
    <div class="card"><div class="label">Internet Ping</div><div class="val blue">$(if ($null -ne $cfPing.AvgMs) { "$($cfPing.AvgMs) ms" } else { 'N/A' })</div></div>
    <div class="card"><div class="label">Router Ping</div><div class="val">$(if ($null -ne $routerPing.AvgMs) { "$($routerPing.AvgMs) ms" } else { 'N/A' })</div></div>
    <div class="card"><div class="label">DNS Shield</div><div class="val">$($dnsShield.State)</div></div>
  </div>

  <div class="banner"><strong>Bottleneck Assessment:</strong> $([System.Net.WebUtility]::HtmlEncode($bottleneck))</div>

  <div class="card" style="margin-bottom:18px;">
    <div style="display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;">
      <strong>Speed &amp; Latency History</strong>
      <div class="tabs">
        <button class="tab active" onclick="setRange(24, this)">24H</button>
        <button class="tab" onclick="setRange(168, this)">7D</button>
        <button class="tab" onclick="setRange(720, this)">30D</button>
      </div>
    </div>
    <div class="charts" style="margin-top:10px;margin-bottom:0;">
      <div><div class="label">Throughput (Mbps) — Download (teal) / Upload (blue)</div><canvas id="speedChart" width="480" height="210"></canvas></div>
      <div><div class="label">Latency (ms) — Internet (blue) / Router (teal)</div><canvas id="pingChart" width="480" height="210"></canvas></div>
    </div>
  </div>

  <div class="card" style="margin-bottom:18px;">
    <strong>Diagnostics</strong>
    <table>
      <thead><tr><th>Check</th><th>Result</th><th>Status</th><th>Details</th></tr></thead>
      <tbody>
        $diagHtml
      </tbody>
    </table>
  </div>

  <div class="card">
    <strong>Traceroute to 1.1.1.1 (Router IP hidden)</strong>
    <pre>$traceHtml</pre>
  </div>
</div>

<script>
const rawHistory = $chartJson;
function drawLineChart(canvasId, seriesList) {
  const c = document.getElementById(canvasId);
  const ctx = c.getContext('2d');
  const w = c.width, h = c.height, pad = 28;
  ctx.clearRect(0, 0, w, h);
  ctx.strokeStyle = '#233040'; ctx.lineWidth = 1;
  for (let i = 0; i <= 4; i++) {
    const y = pad + ((h - pad * 2) * i / 4);
    ctx.beginPath(); ctx.moveTo(pad, y); ctx.lineTo(w - 10, y); ctx.stroke();
  }
  let allVals = [];
  seriesList.forEach(s => s.data.forEach(v => { if (v !== null && !isNaN(v)) allVals.push(v); }));
  if (allVals.length === 0) {
    ctx.fillStyle = '#8b9bb0'; ctx.font = '12px system-ui';
    ctx.fillText('Run analyzer multiple times to populate history.', pad, h / 2);
    return;
  }
  const maxV = Math.max(...allVals, 1) * 1.15;
  ctx.fillStyle = '#8b9bb0'; ctx.font = '11px system-ui';
  ctx.fillText(Math.round(maxV), 4, pad + 4);
  ctx.fillText('0', 8, h - pad + 4);

  seriesList.forEach(s => {
    const pts = s.data.map((v, idx) => {
      if (v === null || isNaN(v)) return null;
      const x = s.data.length === 1 ? (w + pad) / 2 : pad + (idx / (s.data.length - 1)) * (w - pad - 16);
      const y = h - pad - (v / maxV) * (h - pad * 2);
      return { x, y };
    });
    ctx.strokeStyle = s.color; ctx.lineWidth = 2.2;
    ctx.beginPath();
    let started = false;
    pts.forEach(p => {
      if (!p) { started = false; return; }
      if (!started) { ctx.moveTo(p.x, p.y); started = true; } else { ctx.lineTo(p.x, p.y); }
    });
    ctx.stroke();
    ctx.fillStyle = s.color;
    pts.forEach(p => { if (p) { ctx.beginPath(); ctx.arc(p.x, p.y, 3, 0, Math.PI * 2); ctx.fill(); } });
  });
}

function setRange(hours, btn) {
  document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
  if (btn) btn.classList.add('active');
  const cutoff = Date.now() - hours * 3600 * 1000;
  const filtered = rawHistory.filter(r => {
    const d = new Date(r.t.replace(' ', 'T'));
    return isNaN(d.getTime()) || d.getTime() >= cutoff;
  });
  drawLineChart('speedChart', [
    { color: '#2dd4bf', data: filtered.map(r => r.dl) },
    { color: '#38bdf8', data: filtered.map(r => r.ul) }
  ]);
  drawLineChart('pingChart', [
    { color: '#38bdf8', data: filtered.map(r => r.ip) },
    { color: '#2dd4bf', data: filtered.map(r => r.rp) }
  ]);
}
setRange(24, document.querySelector('.tab.active'));
</script>
</body>
</html>
"@

$html | Set-Content -Path $htmlPath -Encoding UTF8

$txtReport = @"
AMBAAN WI-FI GUARD - FULL REPORT ($($now.ToString('yyyy-MM-dd HH:mm:ss')))
SSID: $($wifi.SSID) | Band: $($wifi.Band) | Channel: $($wifi.Channel) | Signal: $($wifi.SignalPct)% ($($wifi.RssiDbm) dBm)
Download: $dlVal | Upload: $ulVal
Router Ping: $rPingVal | Internet Ping: $iPingVal
DNS Shield: $($dnsShield.State) ($($dnsShield.Summary))
Bottleneck: $bottleneck
"@
$txtReport | Set-Content -Path $txtPath -Encoding UTF8

Write-Info "Report saved: $htmlPath"
if (-not $NoOpen) {
    Start-Process $htmlPath
}
