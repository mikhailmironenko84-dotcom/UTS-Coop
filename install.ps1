# UTS-Coop installer (v0.20.0), for both players. Run through "1_INSTALL.bat".
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Files = Join-Path $Here 'files'
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Get-IniEncoding($path) {
  if (-not (Test-Path $path)) { return 'ASCII' }
  $b = [System.IO.File]::ReadAllBytes($path)
  if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return 'Unicode' }
  if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { return 'UTF8' }
  return 'ASCII'
}

Say "=== UNDER the SAND co-op mod, installation (UTS-Coop v0.20.0) ===" Cyan
if (-not (Test-Path -LiteralPath (Join-Path $Files 'dwmapi.dll'))) {
  Say "The folder files is missing. Extract the whole archive to a normal folder first, then run the installer from there." Red
  Say "If the archive is extracted, an antivirus may have removed dwmapi.dll." Yellow
  return
}
Get-ChildItem -Path $Here -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

# 1. The game must be closed
while (Get-Process -Name 'UnderTheSandREDUX*' -ErrorAction SilentlyContinue) {
  Say "The game is running. Close UNDER the SAND and press Enter." Yellow
  Read-Host | Out-Null
}

# 2. Find the game in all Steam libraries
$rel = 'steamapps\common\UNDER the SAND\UnderTheSandREDUX\Binaries\Win64'
$libs = New-Object System.Collections.Generic.List[string]
foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
  $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
  if ($p) { foreach ($v in @($p.SteamPath, $p.InstallPath)) { if ($v) { $libs.Add(($v -replace '/', '\')) } } }
}
foreach ($root in @($libs)) {
  $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
  if (Test-Path $vdf) {
    foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) { $libs.Add(($m.Groups[1].Value -replace '\\\\', '\')) }
  }
}
$Win64 = $null
foreach ($l in ($libs | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ })) {
  $c = Join-Path $l $rel
  if (Test-Path (Join-Path $c 'UnderTheSandREDUX-Win64-Shipping.exe')) { $Win64 = $c; break }
}
while (-not $Win64) {
  Say "The game was not found automatically." Yellow
  Say "Steam -> right-click UNDER the SAND -> Manage -> Browse local files, copy the path from the address bar and paste it here:"
  $in = (Read-Host "Path").Trim('"', ' ')
  foreach ($c in @((Join-Path $in 'UnderTheSandREDUX\Binaries\Win64'), $in)) {
    if (Test-Path (Join-Path $c 'UnderTheSandREDUX-Win64-Shipping.exe')) { $Win64 = $c; break }
  }
}
Say "Game found: $Win64" Green

# 3. Backup of what was there before
$stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Backup = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "UTS-Coop-backup\$stamp"
New-Item -ItemType Directory -Force -Path $Backup | Out-Null
foreach ($n in 'dwmapi.dll', 'ue4ss') {
  $src = Join-Path $Win64 $n
  if (Test-Path $src) { Copy-Item $src -Destination $Backup -Recurse -Force }
}
$Cfg = Join-Path $env:LOCALAPPDATA 'UnderTheSandREDUX\Saved\Config\WindowsNoEditor'
$Saves = Join-Path $env:LOCALAPPDATA 'UnderTheSandREDUX\Saved\SaveGames'
New-Item -ItemType Directory -Force -Path $Cfg | Out-Null
if (Test-Path $Saves) { Copy-Item $Saves -Destination (Join-Path $Backup 'SaveGames') -Recurse -Force }
foreach ($n in 'Engine.ini', 'Game.ini') { $f = Join-Path $Cfg $n; if (Test-Path $f) { Copy-Item $f -Destination $Backup -Force } }
Say "Backup (saves, settings, old files): $Backup" Green

# 4. Mod files
Copy-Item (Join-Path $Files 'dwmapi.dll') -Destination $Win64 -Force
Copy-Item (Join-Path $Files 'ue4ss') -Destination $Win64 -Recurse -Force
$Main = Join-Path $Win64 'ue4ss\Mods\UTSCoop\Scripts\main.lua'
$Ver = [regex]::Match((Get-Content -LiteralPath $Main -Raw), 'local VERSION = "([^"]+)"').Groups[1].Value
$check = @('dwmapi.dll', 'ue4ss\UE4SS.dll')
foreach ($m in 'UTSCoop', 'UTSCoopProbe', 'UTSCoopVoice') {
  foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Files "ue4ss\Mods\$m\Scripts") -File) { $check += "ue4ss\Mods\$m\Scripts\" + $f.Name }
}
foreach ($n in $check) {
  $to = Join-Path $Win64 $n
  if (-not (Test-Path -LiteralPath $to) -or (Get-FileHash -LiteralPath $to).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Files $n)).Hash) {
    Say "This file was not copied: $to" Red
    Say "Usually an antivirus blocks it. Add the game folder to its exceptions and run the installer again." Yellow
    return
  }
}
Say "The mod is in the game folder, version $Ver. Both players need the same version." Green

# 5. Network and voice settings
foreach ($n in 'Engine', 'Game') {
  $f = Join-Path $Cfg "$n.ini"
  if (-not (Test-Path $f)) { New-Item -ItemType File -Path $f | Out-Null }
  $item = Get-Item $f
  $locked = $item.IsReadOnly
  if ($locked) { $item.IsReadOnly = $false }
  $text = Get-Content $f -Raw
  if ($null -eq $text) { $text = '' }
  if ($text -notmatch 'UTSCOOP-BEGIN') {
    $block = Get-Content (Join-Path $Files "config\UTSCOOP_$n.ini") -Raw
    Add-Content -Path $f -Value ("`r`n" + $block) -Encoding (Get-IniEncoding $f)
  }
  if ($locked) { (Get-Item $f).IsReadOnly = $true } # as it was before
}
Say "Network and voice settings are written." Green

Say ""
Say "DONE. Next: start the game through Steam and follow the guide." Cyan
