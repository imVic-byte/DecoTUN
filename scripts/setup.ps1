<#
.SYNOPSIS
    Descarga los binarios oficiales de sing-box (Windows amd64 y Android SFA) en ./bin/
#>
param(
    [string]$Version = "1.14.7",
    [ValidateSet("armeabi-v7a", "arm64-v8a")]
    [string]$AndroidAbi = "armeabi-v7a"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BinDir   = Join-Path $RepoRoot "bin"
New-Item -ItemType Directory -Force -Path $BinDir | Out-Null

$WinUrl = "https://github.com/SagerNet/sing-box/releases/download/v$Version/sing-box-$Version-windows-amd64.zip"
$ApkUrl = "https://github.com/SagerNet/sing-box/releases/download/v$Version/SFA-$Version-$AndroidAbi.apk"

$ZipPath = Join-Path $BinDir "sing-box.zip"
$ExePath = Join-Path $BinDir "sing-box.exe"
$ApkPath = Join-Path $BinDir "SFA-$Version-$AndroidAbi.apk"

Write-Host "[1/3] Descargando sing-box v$Version para Windows (amd64)..." -ForegroundColor Cyan
Invoke-WebRequest -Uri $WinUrl -OutFile $ZipPath -UseBasicParsing
Expand-Archive -Path $ZipPath -DestinationPath $BinDir -Force
$ExtractedExe = Get-ChildItem -Path $BinDir -Recurse -Filter "sing-box.exe" | Select-Object -First 1
Copy-Item $ExtractedExe.FullName $ExePath -Force
Remove-Item $ZipPath -Force
Remove-Item $ExtractedExe.DirectoryName -Recurse -Force

Write-Host "[2/3] Descargando sing-box para Android (SFA $AndroidAbi)..." -ForegroundColor Cyan
Invoke-WebRequest -Uri $ApkUrl -OutFile $ApkPath -UseBasicParsing

Write-Host "[3/3] Validando configuraciones con sing-box check..." -ForegroundColor Cyan
& $ExePath check -c (Join-Path $RepoRoot "configs\windows-client.json")
if ($LASTEXITCODE -ne 0) { throw "Error validando configs/windows-client.json" }

& $ExePath check -c (Join-Path $RepoRoot "configs\deco-server.json")
if ($LASTEXITCODE -ne 0) { throw "Error validando configs/deco-server.json" }

Write-Host ""
Write-Host "Setup completado:" -ForegroundColor Green
Write-Host " - Cliente Windows : $ExePath"
Write-Host " - APK Android TV  : $ApkPath"
Write-Host " - Config TV Box   : $(Join-Path $RepoRoot 'configs\deco-server.json')"
