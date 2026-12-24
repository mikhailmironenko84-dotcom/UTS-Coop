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
try {
    Set-CoopRule @('25.0.0.0/8', '26.0.0.0/8', '100.64.0.0/10', 'LocalSubnet')
    Write-Host 'Done. The firewall lets players in (UDP 7777) only from a VPN (Radmin, Hamachi, Tailscale) and the home network.' -ForegroundColor Green
    Write-Host 'To undo: HOST_3_undo.cmd'
} catch { Write-Host "It did not work: $_" -ForegroundColor Red }
