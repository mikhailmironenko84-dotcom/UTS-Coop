# UTS-Coop friend uninstaller. Run through "2_UNINSTALL.bat".
$ErrorActionPreference = 'Stop'
function Say($t, $c = 'Gray') { Write-Host $t -ForegroundColor $c }
function Get-IniEncoding($path) {
  if (-not (Test-Path $path)) { return 'ASCII' }
  $b = [System.IO.File]::ReadAllBytes($path)
  if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return 'Unicode' }
  if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { return 'UTF8' }
  return 'ASCII'
}
Say "=== UNDER the SAND co-op mod, removal ===" Cyan
while (Get-Process -Name 'UnderTheSandREDUX*' -ErrorAction SilentlyContinue) { Say "Close the game and press Enter." Yellow; Read-Host | Out-Null }
$rel = 'steamapps\common\UNDER the SAND\UnderTheSandREDUX\Binaries\Win64'
$libs = New-Object System.Collections.Generic.List[string]
foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam') {
  $p = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue
  if ($p) { foreach ($v in @($p.SteamPath, $p.InstallPath)) { if ($v) { $libs.Add(($v -replace '/', '\')) } } }
}
foreach ($root in @($libs)) {
  $vdf = Join-Path $root 'steamapps\libraryfolders.vdf'
  if (Test-Path -LiteralPath $vdf) { foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw -Encoding UTF8), '"path"\s+"([^"]+)"')) { $libs.Add(($m.Groups[1].Value -replace '\\\\', '\')) } }
}
$Win64 = $null
foreach ($l in ($libs | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ })) { $c = Join-Path $l $rel; if (Test-Path -LiteralPath $c) { $Win64 = $c; break } }
if (-not $Win64) { $Win64 = (Read-Host "Path to the folder ...\UnderTheSandREDUX\Binaries\Win64").Trim('"', ' ') }
foreach ($n in 'dwmapi.dll', 'ue4ss') { $t = Join-Path $Win64 $n; if (Test-Path -LiteralPath $t) { Remove-Item -LiteralPath $t -Recurse -Force } }
$Cfg = Join-Path $env:LOCALAPPDATA 'UnderTheSandREDUX\Saved\Config\WindowsNoEditor'
foreach ($n in 'Engine.ini', 'Game.ini') {
  $f = Join-Path $Cfg $n
  if (Test-Path $f) {
    $enc = Get-IniEncoding $f
    $t = Get-Content $f -Raw
    $t = [regex]::Replace($t, '(?s)\r?\n?; UTSCOOP-BEGIN.*?; UTSCOOP-END\r?\n?', "`r`n")
    $ro = (Get-Item $f).IsReadOnly; if ($ro) { Set-ItemProperty $f IsReadOnly $false }
    Set-Content -Path $f -Value $t -Encoding $enc -NoNewline
    if ($ro) { Set-ItemProperty $f IsReadOnly $true }
  }
}
Say "The mod is removed, the game is back to normal. The saves were not touched." Green
