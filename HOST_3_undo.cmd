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
$mark = ' [UTS-Coop: turned off]'
function Get-GameBlockRules {
    foreach ($f in Get-NetFirewallApplicationFilter | Where-Object { $_.Program -like '*\UnderTheSandREDUX-Win64-Shipping.exe' }) {
        Get-NetFirewallRule -AssociatedNetFirewallApplicationFilter $f | Where-Object { "$($_.Direction)" -eq 'Inbound' -and "$($_.Action)" -eq 'Block' }
    }
}
try {
    $old = @(Get-NetFirewallRule -DisplayName 'UTS-Coop' -ErrorAction SilentlyContinue)
    foreach ($r in $old) { Remove-NetFirewallRule -Name $r.Name }
    Write-Host "Firewall: UTS-Coop rules removed: $($old.Count)." -ForegroundColor Green
} catch { Write-Host "Firewall: it did not work: $_" -ForegroundColor Red }
try {
    $back = @(Get-GameBlockRules | Where-Object { "$($_.Description)".EndsWith($mark) })
    foreach ($r in $back) {
        Set-NetFirewallRule -Name $r.Name -Enabled True
        try { Set-NetFirewallRule -Name $r.Name -Description ("$($r.Description)".Substring(0, "$($r.Description)".Length - $mark.Length)) } catch { } # Windows may refuse an empty text; the rule works again all the same
    }
    if ($back.Count -gt 0) { Write-Host "Firewall: blocking rules of the game turned on again: $($back.Count)." -ForegroundColor Green }
} catch { Write-Host "Blocking rules: it did not work: $_" -ForegroundColor Red }
try {
    $maps = (New-Object -ComObject HNetCfg.NATUPnP).StaticPortMappingCollection
    $map = $null
    if ($maps) { try { $map = $maps.Item(7777, 'UDP') } catch { } }
    if ($map -and $map.Description -eq 'UTS-Coop') { $maps.Remove(7777, 'UDP'); Write-Host 'Router: the port forwarding is removed.' -ForegroundColor Green }
    elseif ($map) { Write-Host 'Router: port 7777 was not forwarded by this script, it was left alone.' }
    else { Write-Host 'Router: there is no forwarding made by this script.' }
} catch { Write-Host "Router: it did not work: $_. If the port was forwarded, remove it on the router page." -ForegroundColor Red }
Write-Host 'To play over a VPN again, run HOST_1_firewall_for_VPN.cmd.'
