<# :
@echo off
chcp 65001 >nul
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (Get-Content -LiteralPath $env:SELF -Raw -Encoding UTF8)"
pause
exit /b
#>
$mark = ' [UTS-Coop: turned off]'
function Get-GameBlockRules {
    foreach ($f in Get-NetFirewallApplicationFilter | Where-Object { $_.Program -like '*\UnderTheSandREDUX-Win64-Shipping.exe' }) {
        Get-NetFirewallRule -AssociatedNetFirewallApplicationFilter $f | Where-Object { "$($_.Direction)" -eq 'Inbound' -and "$($_.Action)" -eq 'Block' }
    }
}
$todo = New-Object System.Collections.Generic.List[string]
function Line($name, $text, $color = 'Gray') { Write-Host ('{0,-24}' -f $name) -NoNewline; Write-Host $text -ForegroundColor $color }
Write-Host 'Network check for UTS-Coop. It changes nothing and takes up to a minute.' -ForegroundColor Cyan
$isHost = (Read-Host 'Who are you? 1 = host (the friend joins you), 2 = friend. Type the number and press Enter').Trim() -eq '1'
Write-Host ''

# 1. VPN
$names = @{}; Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue | ForEach-Object { $names[[int]$_.ifIndex] = "$($_.Name) $($_.InterfaceDescription)" }
$vpns = @(foreach ($a in Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { "$($_.AddressState)" -eq 'Preferred' }) {
    $n = "$($names[[int]$a.InterfaceIndex]) $($a.InterfaceAlias)"; $ip = $a.IPAddress
    $kind = if ($ip -like '26.*') { 'Radmin' } elseif ($ip -like '25.*') { 'Hamachi' } elseif ($n -like '*ZeroTier*') { 'ZeroTier' } elseif ($n -like '*Tailscale*') { 'Tailscale' }
    if ($kind) { [pscustomobject]@{ Kind = $kind; IP = $ip } }
})
if ($vpns.Count) { Line 'VPN' (($vpns | ForEach-Object { "$($_.Kind) $($_.IP)" }) -join ', ') Green }
else { Line 'VPN' 'not turned on' Yellow; $todo.Add('turn on the same VPN as the other player (Radmin, ZeroTier or Tailscale) and join the same network') }

# 2. zapret: he may keep Radmin from connecting
$zapret = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(winws2?|goodbyedpi)$' })
if ($zapret.Count) { Line 'zapret' 'running' Yellow; if (-not $vpns.Count) { $todo.Insert(0, 'turn zapret off, wait until the VPN is connected, then turn zapret on again') } }
else { Line 'zapret' 'not running' }

if ($isHost) {
    # 3. firewall
    $allow = @(Get-NetFirewallRule -DisplayName 'UTS-Coop' -ErrorAction SilentlyContinue | Where-Object { "$($_.Enabled)" -eq 'True' })
    if ($allow.Count) { Line 'Firewall' 'the rule UTS-Coop is there' Green } else { Line 'Firewall' 'there is no rule UTS-Coop' Yellow; $todo.Add('run HOST_1_firewall_for_VPN.cmd') }
    $stop = @(Get-GameBlockRules | Where-Object { "$($_.Enabled)" -eq 'True' })
    if ($stop.Count) { Line 'Blocking rules' "$($stop.Count), the friend cannot join" Red; if ($allow.Count) { $todo.Add('run HOST_1_firewall_for_VPN.cmd and agree to turn the blocking rules off') } } else { Line 'Blocking rules' 'none' Green }
    # 4. the port
    $busy = @(Get-NetUDPEndpoint -LocalPort 7777 -ErrorAction SilentlyContinue | ForEach-Object { (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).ProcessName } | Sort-Object -Unique)
    $alien = @($busy | Where-Object { $_ -notlike 'UnderTheSandREDUX*' })
    if ($alien.Count) { Line 'UDP port 7777' "taken by: $($alien -join ', ')" Red; $todo.Add("close $($alien -join ', '): this program has taken the port of the game") }
    elseif ($busy.Count) { Line 'UDP port 7777' 'opened by the game' Green } else { Line 'UDP port 7777' 'free, the game will take it' Green }
    # 5. without a VPN: only matters if there is none
    $hops = @(tracert -d -h 3 -w 700 1.1.1.1 | ForEach-Object { if ($_ -match '^\s+(\d)\s.*?(\d+\.\d+\.\d+\.\d+)\s*$') { [pscustomobject]@{ N = [int]$Matches[1]; IP = $Matches[2] } } })
    $second = ($hops | Where-Object { $_.N -eq 2 } | Select-Object -First 1).IP
    if ($second -match '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.' ) { Line 'Direct, without a VPN' 'impossible: the provider uses a shared address (CGNAT)' Yellow }
    elseif ($second -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') { Line 'Direct, without a VPN' "may not work: the provider or a second router stands between this computer and the internet ($second)" Yellow }
    elseif ($second) { Line 'Direct, without a VPN' 'no shared address of the provider seen, HOST_2 is worth a try' } else { Line 'Direct, without a VPN' 'could not find out' }
    $upnp = $null; try { $upnp = (New-Object -ComObject HNetCfg.NATUPnP).StaticPortMappingCollection } catch { }
    if ($upnp) { Line 'UPnP on the router' 'answers, HOST_2 will open the port by itself' } else { Line 'UPnP on the router' 'does not answer, without a VPN the port has to be opened by hand' }
}
Write-Host ''
if ($todo.Count) { Write-Host "WHAT TO DO: $($todo -join '; ')." -ForegroundColor Yellow }
elseif ($isHost) { Write-Host "WHAT TO DO: nothing, all is ready. The friend types: coop $(($vpns | ForEach-Object { $_.IP }) -join ' ')" -ForegroundColor Green }
else { Write-Host 'WHAT TO DO: nothing, all is ready. Start the game and wait for the address from the host.' -ForegroundColor Green }
