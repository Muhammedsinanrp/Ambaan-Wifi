<#
.SYNOPSIS
    Ambaan Wi-Fi Guard - DNS Shield (Scam & Malware Filter) Module
.DESCRIPTION
    Inspects DNS servers on connected adapters, classifies filtering vs plain vs router DNS,
    tests resolution with Resolve-DnsName, flags common DNS typos, and optionally applies
    Cloudflare's free malware/scam filtering DNS (1.1.1.2 / 1.0.0.2) with UAC elevation.
#>
param(
    [switch]$Check,
    [switch]$Apply,
    [switch]$Reset,
    [int]$InterfaceIndex = 0
)

$script:DnsPlaceholders = @(
    'fec0:0:0:ffff::1',
    'fec0:0:0:ffff::2',
    'fec0:0:0:ffff::3'
)

$script:FilteringResolvers = @{
    '1.1.1.2'              = 'Cloudflare Security (Malware)'
    '1.0.0.2'              = 'Cloudflare Security (Malware)'
    '1.1.1.3'              = 'Cloudflare Family (Malware + Adult)'
    '1.0.0.3'              = 'Cloudflare Family (Malware + Adult)'
    '2606:4700:4700::1112' = 'Cloudflare Security IPv6'
    '2606:4700:4700::1002' = 'Cloudflare Security IPv6'
    '2606:4700:4700::1113' = 'Cloudflare Family IPv6'
    '2606:4700:4700::1003' = 'Cloudflare Family IPv6'
    '9.9.9.9'              = 'Quad9 (Malware Blocking)'
    '149.112.112.112'      = 'Quad9 (Malware Blocking)'
    '9.9.9.11'             = 'Quad9 ECS (Malware Blocking)'
    '149.112.112.11'       = 'Quad9 ECS (Malware Blocking)'
    '2620:fe::fe'          = 'Quad9 IPv6'
    '2620:fe::9'           = 'Quad9 IPv6'
    '94.140.14.14'         = 'AdGuard DNS (Ads + Malware)'
    '94.140.15.15'         = 'AdGuard DNS (Ads + Malware)'
    '94.140.14.15'         = 'AdGuard Family'
    '94.140.15.16'         = 'AdGuard Family'
    '2a10:50c0::ad1:ff'    = 'AdGuard DNS IPv6'
    '2a10:50c0::ad2:ff'    = 'AdGuard DNS IPv6'
    '185.228.168.9'        = 'CleanBrowsing Security'
    '185.228.169.9'        = 'CleanBrowsing Security'
    '185.228.168.168'      = 'CleanBrowsing Family'
    '185.228.169.168'      = 'CleanBrowsing Family'
    '208.67.222.123'       = 'OpenDNS FamilyShield'
    '208.67.220.123'       = 'OpenDNS FamilyShield'
}

$script:PlainResolvers = @{
    '1.1.1.1'        = 'Cloudflare Plain (No Filtering)'
    '1.0.0.1'        = 'Cloudflare Plain (No Filtering)'
    '8.8.8.8'        = 'Google DNS (No Filtering)'
    '8.8.4.4'        = 'Google DNS (No Filtering)'
    '208.67.222.222' = 'OpenDNS Standard'
    '208.67.220.220' = 'OpenDNS Standard'
    '9.9.9.10'       = 'Quad9 Unfiltered'
}

$script:KnownTypos = @{
    '8.8.8.4' = 'Did you mean 8.8.4.4 or 8.8.8.8?'
    '8.8.4.8' = 'Did you mean 8.8.4.4 or 8.8.8.8?'
    '1.1.2.1' = 'Did you mean 1.1.1.2 or 1.1.1.1?'
    '1.0.2.0' = 'Did you mean 1.0.0.2?'
    '9.9.9.8' = 'Did you mean 9.9.9.9?'
}

function Test-IsPrivateOrRouterIp {
    param(
        [string]$Ip,
        [string[]]$AdapterIpv6Prefixes = @()
    )
    if ([string]::IsNullOrWhiteSpace($Ip)) { return $false }
    $clean = $Ip.Split('%')[0].Trim().ToLowerInvariant()

    # IPv4 private / loopback / link-local
    if ($clean -match '^10\.' -or
        $clean -match '^192\.168\.' -or
        $clean -match '^127\.' -or
        $clean -match '^169\.254\.' -or
        $clean -match '^172\.(1[6-9]|2[0-9]|3[0-1])\.') {
        return $true
    }

    # IPv6 link-local, ULA, loopback, or same /64 as adapter
    if ($clean -eq '::1' -or $clean.StartsWith('fe80:') -or $clean.StartsWith('fc') -or $clean.StartsWith('fd')) {
        return $true
    }

    if ($clean.Contains(':') -and $AdapterIpv6Prefixes.Count -gt 0) {
        try {
            $addr = [System.Net.IPAddress]::Parse($clean)
            $bytes = $addr.GetAddressBytes()
            if ($bytes.Length -eq 16) {
                $prefix = ($bytes[0..7] | ForEach-Object { $_.ToString('x2') }) -join ''
                if ($AdapterIpv6Prefixes -contains $prefix) {
                    return $true
                }
            }
        } catch { }
    }

    return $false
}

function Get-AdapterIpv6Prefixes {
    param([int]$IfIndex)
    $prefixes = @()
    try {
        $ips = Get-NetIPAddress -InterfaceIndex $IfIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue
        foreach ($ip in $ips) {
            $raw = $ip.IPAddress.Split('%')[0]
            if ($raw.StartsWith('fe80:') -or $raw -eq '::1') { continue }
            $addr = [System.Net.IPAddress]::Parse($raw)
            $bytes = $addr.GetAddressBytes()
            if ($bytes.Length -eq 16) {
                $prefixes += (($bytes[0..7] | ForEach-Object { $_.ToString('x2') }) -join '')
            }
        }
    } catch { }
    return $prefixes
}

function Get-DnsShieldStatus {
    [CmdletBinding()]
    param(
        [switch]$SkipLiveQuery
    )

    $adapters = @()
    try {
        $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
            $_.Status -eq 'Up' -and $_.Virtual -eq $false -and $_.InterfaceDescription -notmatch 'Loopback|Virtual|Hyper-V|Bluetooth'
        })
        if ($adapters.Count -eq 0) {
            $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Loopback' })
        }
    } catch { }

    $serverResults = @()
    $hasFiltering = $false
    $hasWarning = $false
    $primaryAdapter = $null

    foreach ($adapter in $adapters) {
        if (-not $primaryAdapter -and $adapter.Name -match 'Wi-Fi|Wireless|WLAN') {
            $primaryAdapter = $adapter
        }
        $v6Prefixes = Get-AdapterIpv6Prefixes -IfIndex $adapter.ifIndex
        $dnsEntries = @()
        try {
            $dnsEntries = @(Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue)
        } catch { }

        foreach ($entry in $dnsEntries) {
            foreach ($srv in $entry.ServerAddresses) {
                $norm = $srv.Split('%')[0].Trim().ToLowerInvariant()
                if ($script:DnsPlaceholders -contains $norm) { continue }

                $category = 'Plain'
                $provider = 'Custom / ISP Resolver'
                $typoNote = $null

                if ($script:KnownTypos.ContainsKey($norm)) {
                    $category = 'Typo'
                    $provider = $script:KnownTypos[$norm]
                    $typoNote = $provider
                    $hasWarning = $true
                } elseif ($script:FilteringResolvers.ContainsKey($norm)) {
                    $category = 'Filtering'
                    $provider = $script:FilteringResolvers[$norm]
                    $hasFiltering = $true
                } elseif ($script:PlainResolvers.ContainsKey($norm)) {
                    $category = 'Plain'
                    $provider = $script:PlainResolvers[$norm]
                } elseif (Test-IsPrivateOrRouterIp -Ip $norm -AdapterIpv6Prefixes $v6Prefixes) {
                    $category = 'Router'
                    $provider = 'Router / Local Gateway DNS'
                }

                $responds = $null
                $latencyMs = $null
                if (-not $SkipLiveQuery) {
                    $sw = [System.Diagnostics.Stopwatch]::StartNew()
                    try {
                        $null = Resolve-DnsName -Name 'example.com' -Server $norm -DnsOnly -QuickTimeout -ErrorAction Stop
                        $sw.Stop()
                        $responds = $true
                        $latencyMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
                    } catch {
                        $sw.Stop()
                        $responds = $false
                        $hasWarning = $true
                    }
                }

                $serverResults += [pscustomobject]@{
                    AdapterName   = $adapter.Name
                    InterfaceIdx  = $adapter.ifIndex
                    Server        = $srv
                    Category      = $category
                    Provider      = $provider
                    Responds      = $responds
                    LatencyMs     = $latencyMs
                    TypoWarning   = $typoNote
                }
            }
        }
    }

    if (-not $primaryAdapter -and $adapters.Count -gt 0) {
        $primaryAdapter = $adapters[0]
    }

    $unresponsiveCount = @($serverResults | Where-Object { $_.Responds -eq $false }).Count
    $typoCount = @($serverResults | Where-Object { $_.Category -eq 'Typo' }).Count

    $summaryState = if ($hasFiltering -and $unresponsiveCount -eq 0 -and $typoCount -eq 0) {
        'ON'
    } elseif ($hasFiltering) {
        'PARTIAL'
    } else {
        'OFF'
    }

    $summaryText = switch ($summaryState) {
        'ON'      { 'DNS Shield ON (Scam & malware filter active)' }
        'PARTIAL' { 'DNS Shield PARTIAL (Filtering active, but some DNS checks warned)' }
        default   { 'DNS Shield OFF (No scam/malware filtering resolver detected)' }
    }

    return [pscustomobject]@{
        State              = $summaryState
        Summary            = $summaryText
        HasFiltering       = $hasFiltering
        HasWarning         = $hasWarning
        UnresponsiveCount  = $unresponsiveCount
        TypoCount          = $typoCount
        PrimaryAdapterName = if ($primaryAdapter) { $primaryAdapter.Name } else { $null }
        PrimaryIfIndex     = if ($primaryAdapter) { $primaryAdapter.ifIndex } else { 0 }
        Servers            = $serverResults
        CheckedAt          = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
}

function Invoke-ElevatedDnsChange {
    param(
        [ValidateSet('Apply', 'Reset')]
        [string]$Action,
        [int]$IfIndex = 0
    )

    if ($IfIndex -le 0) {
        $status = Get-DnsShieldStatus -SkipLiveQuery
        $IfIndex = $status.PrimaryIfIndex
    }
    if ($IfIndex -le 0) {
        throw 'No active network adapter found to update DNS settings.'
    }

    $scriptPath = $PSCommandPath
    $argFlag = if ($Action -eq 'Apply') { '-Apply' } else { '-Reset' }
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" $argFlag -InterfaceIndex $IfIndex"

    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs -Verb RunAs -Wait -PassThru
    return ($proc.ExitCode -eq 0)
}

function Apply-CloudflareScamFilter {
    param([int]$IfIndex)
    if ($IfIndex -le 0) {
        $status = Get-DnsShieldStatus -SkipLiveQuery
        $IfIndex = $status.PrimaryIfIndex
    }
    if ($IfIndex -le 0) { throw 'No active network adapter found.' }
    Set-DnsClientServerAddress -InterfaceIndex $IfIndex -ServerAddresses @('1.1.1.2', '1.0.0.2') -ErrorAction Stop
    Clear-DnsClientCache -ErrorAction SilentlyContinue
}

function Reset-DnsToAutomatic {
    param([int]$IfIndex)
    if ($IfIndex -le 0) {
        $status = Get-DnsShieldStatus -SkipLiveQuery
        $IfIndex = $status.PrimaryIfIndex
    }
    if ($IfIndex -le 0) { throw 'No active network adapter found.' }
    Set-DnsClientServerAddress -InterfaceIndex $IfIndex -ResetServerAddresses -ErrorAction Stop
    Clear-DnsClientCache -ErrorAction SilentlyContinue
}

# CLI execution support for UAC-elevated calls or standalone checks
if ($Apply) {
    Apply-CloudflareScamFilter -IfIndex $InterfaceIndex
    exit 0
}
if ($Reset) {
    Reset-DnsToAutomatic -IfIndex $InterfaceIndex
    exit 0
}
if ($Check) {
    $res = Get-DnsShieldStatus
    $res | Format-List State, Summary, PrimaryAdapterName, CheckedAt
    $res.Servers | Format-Table AdapterName, Server, Category, Provider, Responds, LatencyMs -AutoSize
}
