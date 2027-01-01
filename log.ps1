# UTS-Coop: copies the log of the last game to the desktop. Run through "3_COLLECT_LOG.bat".
$ErrorActionPreference = 'Stop'
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }
Say "=== UNDER the SAND co-op mod, log ===" Cyan
# Find the game in all Steam libraries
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
$Log = Join-Path $Win64 'ue4ss\UE4SS.log'
if (-not (Test-Path -LiteralPath $Log)) { Say "No log: $Log. The mod is not installed, or the game has not been started yet." Red; return }
$stamp = (Get-Item -LiteralPath $Log).LastWriteTime.ToString('yyyy-MM-dd_HH-mm')
$Out = Join-Path ([Environment]::GetFolderPath('Desktop')) "UTS-Coop_${env:USERNAME}_$stamp.log"
Copy-Item -LiteralPath $Log -Destination $Out -Force
Say "DONE. The file is on the desktop: $Out" Green
Say "Attach it to the report and write what went wrong and at what time." Cyan
