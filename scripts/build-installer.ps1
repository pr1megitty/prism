# Builds Prism for Windows and wraps it in one installer: dist\Prism-Setup-<version>.exe
# Needs Flutter and Inno Setup 6 (winget install JRSoftware.InnoSetup).
param([string]$Version = "0.6.0")

$ErrorActionPreference = "Stop"
Set-Location (Split-Path $PSScriptRoot -Parent)

flutter pub get
flutter build windows --release
& "$PSScriptRoot\use-full-mpv.ps1"

# Visual C++ runtime DLLs, so the app also starts on PCs that never installed them
$release = "build\windows\x64\runner\Release"
foreach ($dll in "msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll") {
  $src = Join-Path $env:SystemRoot "System32\$dll"
  if (Test-Path $src) { Copy-Item $src $release -Force }
}

$iscc = $null
$cmd = Get-Command iscc.exe -ErrorAction SilentlyContinue
if ($cmd) { $iscc = $cmd.Source }
if (-not $iscc) {
  foreach ($p in @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")) {
    if (Test-Path $p) { $iscc = $p; break }
  }
}
if (-not $iscc) { throw "Inno Setup 6 was not found. Install it with: winget install JRSoftware.InnoSetup" }

& $iscc "/DMyAppVersion=$Version" "installer\prism.iss"
Write-Host ""
Write-Host "Done: dist\Prism-Setup-$Version.exe"
