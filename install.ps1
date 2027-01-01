# UTS-Coop installer (v0.21.0), for both players. Run through "1_INSTALL.bat".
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

Say "=== UNDER the SAND co-op mod, installation (UTS-Coop v0.21.0) ===" Cyan
if (-not (Test-Path -LiteralPath (Join-Path $Files 'dwmapi.dll'))) {
  Say "The folder files is missing. Extract the whole archive to a normal folder first, then run the installer from there." Red
  Say "If the archive is extracted, an antivirus may have removed dwmapi.dll." Yellow
  return
}
Get-ChildItem -LiteralPath $Here -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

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
  if (Test-Path -LiteralPath $vdf) {
    foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw -Encoding UTF8), '"path"\s+"([^"]+)"')) { $libs.Add(($m.Groups[1].Value -replace '\\\\', '\')) }
  }
}
$Win64 = $null
foreach ($l in ($libs | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ })) {
  $c = Join-Path $l $rel
  if (Test-Path -LiteralPath (Join-Path $c 'UnderTheSandREDUX-Win64-Shipping.exe')) { $Win64 = $c; break }
}
while (-not $Win64) {
  Say "The game was not found automatically." Yellow
  Say "Steam -> right-click UNDER the SAND -> Manage -> Browse local files, copy the path from the address bar and paste it here:"
  $in = (Read-Host "Path").Trim('"', ' ')
  foreach ($c in @((Join-Path $in 'UnderTheSandREDUX\Binaries\Win64'), $in)) {
    if (Test-Path -LiteralPath (Join-Path $c 'UnderTheSandREDUX-Win64-Shipping.exe')) { $Win64 = $c; break }
  }
}
Say "Game found: $Win64" Green

# 3. Backup of what was there before
$stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$Backup = Join-Path ([Environment]::GetFolderPath('MyDocuments')) "UTS-Coop-backup\$stamp"
New-Item -ItemType Directory -Force -Path $Backup | Out-Null
foreach ($n in 'dwmapi.dll', 'ue4ss') {
  $src = Join-Path $Win64 $n
  if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $Backup -Recurse -Force }
}
$Cfg = Join-Path $env:LOCALAPPDATA 'UnderTheSandREDUX\Saved\Config\WindowsNoEditor'
$Saves = Join-Path $env:LOCALAPPDATA 'UnderTheSandREDUX\Saved\SaveGames'
New-Item -ItemType Directory -Force -Path $Cfg | Out-Null
if (Test-Path $Saves) { Copy-Item $Saves -Destination (Join-Path $Backup 'SaveGames') -Recurse -Force }
foreach ($n in 'Engine.ini', 'Game.ini') { $f = Join-Path $Cfg $n; if (Test-Path $f) { Copy-Item $f -Destination $Backup -Force } }
Say "Backup (saves, settings, old files): $Backup" Green

# 4. Mod files
$Ours = 'UTSCoop', 'UTSCoopProbe', 'UTSCoopVoice'
$Mods = Join-Path $Files 'ue4ss\Mods'
$Line = $null # v0.21.0: started in the folder of the Steam Workshop: UE4SS reads the mod from there, and Steam renews it. The path is counted from the folder ue4ss, so it stays right when Steam moves the library
if ($Here -match '^(.+)\\steamapps\\workshop\\content\\1062960\\\d+$') {
  $Line = $Mods
  if ($Win64 -eq (Join-Path $Matches[1] $rel)) { $Line = '..\..\..\..\..\..' + $Mods.Substring("$($Matches[1])\steamapps".Length) }
  $Line = $Line.Replace('\', '/')
  if ($Line -match '[^ -~]') { # UE4SS reads its settings byte by byte
    $Line = $null
    Say "The path to the Workshop folder contains letters that UE4SS cannot read, so the mod is copied into the game folder. Run this installer after every update of the mod." Yellow
  }
}
Copy-Item -LiteralPath (Join-Path $Files 'dwmapi.dll') -Destination $Win64 -Force
Copy-Item -LiteralPath (Join-Path $Files 'ue4ss') -Destination $Win64 -Recurse -Force
$Ini = Join-Path $Win64 'ue4ss\UE4SS-settings.ini' # fresh from the package, without a line of an earlier installation
if ($Line) {
  foreach ($m in $Ours) { Remove-Item -LiteralPath (Join-Path $Win64 "ue4ss\Mods\$m") -Recurse -Force }
  [IO.File]::WriteAllText($Ini, [IO.File]::ReadAllText($Ini).Replace('[Overrides]', "[Overrides]`n+ModsFolderPaths = $Line"))
}
$Main = Join-Path $Mods 'UTSCoop\Scripts\main.lua'
$Ver = [regex]::Match((Get-Content -LiteralPath $Main -Raw), 'local VERSION = "([^"]+)"').Groups[1].Value
$check = @('dwmapi.dll', 'ue4ss\UE4SS.dll')
if (-not $Line) { foreach ($m in $Ours) {
  foreach ($f in Get-ChildItem -LiteralPath (Join-Path $Files "ue4ss\Mods\$m\Scripts") -File) { $check += "ue4ss\Mods\$m\Scripts\" + $f.Name }
} }
$bad = $null
foreach ($n in $check) {
  $to = Join-Path $Win64 $n
  if (-not (Test-Path -LiteralPath $to) -or (Get-FileHash -LiteralPath $to).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Files $n)).Hash) { $bad = $to; break }
}
if ($Line -and -not $bad) { # does the line that is in the game now lead to this folder?
  $now = [regex]::Match([IO.File]::ReadAllText($Ini), '(?m)^\+ModsFolderPaths = (.+?)\r?$').Groups[1].Value
  if ([IO.Path]::GetFullPath([IO.Path]::Combine((Join-Path $Win64 'ue4ss'), $now)) -ne $Mods) { $bad = $Ini }
}
if ($bad) {
  Say "This file was not copied: $bad" Red
  Say "Usually an antivirus blocks it. Add the game folder to its exceptions and run the installer again." Yellow
  return
}
if ($Line) { Say "The game reads the mod from the folder of the Steam Workshop, version $Ver. Steam keeps it up to date, this installer is not needed again." Green }
else { Say "The mod is in the game folder, version $Ver. Both players need the same version." Green }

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
    $block = Get-Content -LiteralPath (Join-Path $Files "config\UTSCOOP_$n.ini") -Raw
    Add-Content -Path $f -Value ("`r`n" + $block) -Encoding (Get-IniEncoding $f)
  }
  if ($locked) { (Get-Item $f).IsReadOnly = $true } # as it was before
}
Say "Network and voice settings are written." Green

Say ""
Say "DONE. Next: start the game through Steam and follow the guide." Cyan
