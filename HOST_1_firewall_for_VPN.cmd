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
$vpn = @('25.0.0.0/8', '26.0.0.0/8', '100.64.0.0/10', 'LocalSubnet')
function Set-CoopRule($from) {
    $old = @(Get-NetFirewallRule -DisplayName 'UTS-Coop' -ErrorAction SilentlyContinue)
    $new = @(New-NetFirewallRule -DisplayName 'UTS-Coop' -Direction Inbound -Action Allow -Protocol UDP -LocalPort 7777 -RemoteAddress $from -Profile Any)
    $new += New-NetFirewallRule -DisplayName 'UTS-Coop' -Direction Inbound -Action Allow -Protocol ICMPv4 -IcmpType 8 -RemoteAddress $vpn -Profile Any
    foreach ($r in $old) { Remove-NetFirewallRule -Name $r.Name }
    foreach ($r in $new) { if (-not (Get-NetFirewallRule -Name $r.Name -ErrorAction SilentlyContinue)) { throw 'the rule was not created' } }
}
$mark = ' [UTS-Coop: turned off]'
function Get-GameBlockRules {
    foreach ($f in Get-NetFirewallApplicationFilter | Where-Object { $_.Program -like '*\UnderTheSandREDUX-Win64-Shipping.exe' }) {
        Get-NetFirewallRule -AssociatedNetFirewallApplicationFilter $f | Where-Object { "$($_.Direction)" -eq 'Inbound' -and "$($_.Action)" -eq 'Block' }
    }
}
try {
    Set-CoopRule $vpn
    Write-Host 'Done. The firewall lets players in (UDP 7777) only from a VPN (Radmin, Hamachi, Tailscale) and the home network.' -ForegroundColor Green
    Write-Host 'To undo: HOST_3_undo.cmd'
} catch { Write-Host "It did not work: $_" -ForegroundColor Red }
try {
    $stop = @(Get-GameBlockRules | Where-Object { "$($_.Enabled)" -eq 'True' })
    if ($stop.Count -gt 0) {
        Write-Host "The firewall has rules that forbid this game to accept connections: $($stop.Count). They are stronger than the allowing one, the friend cannot join." -ForegroundColor Yellow
        if ((Read-Host 'Turn them off? HOST_3 turns them on again. Type YES and press Enter') -match '^\s*yes\s*$') {
            foreach ($r in $stop) { Set-NetFirewallRule -Name $r.Name -Enabled False -Description ("$($r.Description)" + $mark) }
            Write-Host 'The blocking rules are turned off.' -ForegroundColor Green
        } else { Write-Host 'The blocking rules were left as they are, the friend cannot join.' -ForegroundColor Yellow }
    }
} catch { Write-Host "Blocking rules: it did not work: $_" -ForegroundColor Red }
