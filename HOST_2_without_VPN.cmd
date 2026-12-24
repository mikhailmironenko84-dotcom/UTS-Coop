<# :
@echo off
chcp 65001 >nul
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (Get-Content -LiteralPath $env:SELF -Raw -Encoding UTF8)"
pause
exit /b
#>
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    Write-Host 'Administrator rights are needed, Windows will ask for permission now.'
    try { Start-Process -FilePath $env:SELF -Verb RunAs } catch { Write-Host 'Permission was not given, nothing was changed.' }
    return
}
$ErrorActionPreference = 'Stop'
function Set-CoopRule($from) {
    $old = @(Get-NetFirewallRule -DisplayName 'UTS-Coop' -ErrorAction SilentlyContinue)
    $new = New-NetFirewallRule -DisplayName 'UTS-Coop' -Direction Inbound -Action Allow -Protocol UDP -LocalPort 7777 -RemoteAddress $from -Profile Any
    foreach ($r in $old) { Remove-NetFirewallRule -Name $r.Name }
    if (-not (Get-NetFirewallRule -Name $new.Name -ErrorAction SilentlyContinue)) { throw 'the rule was not created' }
}
function Get-HomeAddress {
    $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
    (Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 | Select-Object -First 1).IPAddress
}
Write-Host 'WARNING. This option is for playing WITHOUT a VPN.' -ForegroundColor Yellow
Write-Host 'UDP port 7777 of this computer will be open to the whole internet: in the firewall and on the router.'
Write-Host 'Anyone who learns the address can join the game. After playing, run HOST_3_undo.cmd.'
Write-Host 'With Radmin or Tailscale this option is not needed.'
if ((Read-Host 'Continue? Type YES and press Enter') -notmatch '^\s*yes\s*$') { Write-Host 'Nothing was changed.'; return }
try { Set-CoopRule 'Any'; Write-Host 'Firewall: the port is open.' -ForegroundColor Green }
catch { Write-Host "Firewall: it did not work: $_" -ForegroundColor Red; return }
$byHand = 'Open the port on the router by hand: external UDP 7777 to this computer, port 7777.'
try {
    $mine = Get-HomeAddress
    $maps = (New-Object -ComObject HNetCfg.NATUPnP).StaticPortMappingCollection
    if (-not $maps) { Write-Host "The router does not answer over UPnP. $byHand Address of this computer: $mine" -ForegroundColor Yellow; return }
    $busy = $null
    try { $busy = $maps.Item(7777, 'UDP') } catch { }
    if ($busy -and $busy.InternalClient -ne $mine) { Write-Host "On the router port 7777 already belongs to computer $($busy.InternalClient), it was left alone. $byHand" -ForegroundColor Yellow; return }
    $map = $maps.Add(7777, 'UDP', 7777, $mine, $true, 'UTS-Coop')
    $ip = $map.ExternalIPAddress
    Write-Host "Router: the port is forwarded to $mine." -ForegroundColor Green
    if ($ip -match '^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.' -or $ip -match '^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)') {
        Write-Host "The external address of the router, $ip, is not a public one: the provider uses a shared address (CGNAT)." -ForegroundColor Yellow
        Write-Host 'Nobody can join from outside. Use a VPN (Radmin or Tailscale) or get a public IP from the provider.'
    } elseif ($ip) { Write-Host "The friend types in the game console:  coop $ip" -ForegroundColor Cyan }
    else { Write-Host 'The router did not tell its external address, look it up on the router page.' }
} catch { Write-Host "Router: it did not work: $_" -ForegroundColor Red; Write-Host $byHand }
