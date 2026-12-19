# build-release.ps1 — build the complete Wenshu runtime payload, then wrap it with the SayIt wizard.
param(
  [string]$Version = '1.1.0',
  [switch]$SkipZip,
  [switch]$SkipExe,
  [switch]$KeepStage
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$PackageRoot = Join-Path (Split-Path $Root -Parent) 'wenshu-package'
$FullBuilder = Join-Path $PackageRoot 'build-package.ps1'
$FullOut = Join-Path $Root 'out-full'
$Stage = Join-Path $Root ('stage\WenshuIME-' + $Version)
$Out = Join-Path $Root 'out'
$ProfileRoot = Join-Path $Root 'rime-sandbox'
$DataRoot = Join-Path $PackageRoot 'profile-data'
$TrayExe = Join-Path $Root 'dev\tray-brand\target\x86_64-pc-windows-gnu\release\wenshu-brand-tray.exe'
if (-not (Test-Path $FullBuilder)) { throw "完整打包器不存在: $FullBuilder" }
if (-not (Test-Path $ProfileRoot)) { throw "文枢配置目录不存在: $ProfileRoot" }
if (-not (Test-Path $DataRoot)) { throw "发布数据目录不存在: $DataRoot" }
if (Test-Path (Join-Path $Root 'stage')) { Remove-Item (Join-Path $Root 'stage') -Recurse -Force }
if (Test-Path $FullOut) { Remove-Item $FullOut -Recurse -Force }
New-Item -ItemType Directory -Path $FullOut -Force | Out-Null
$builderArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$FullBuilder,'-Version',$Version,'-OutDir',$FullOut,'-PkgRoot',$PackageRoot,'-RepoRoot',$Root,'-ProfileRoot',$ProfileRoot,'-DataRoot',$DataRoot,'-TrayExe',$TrayExe,'-SkipZip','-SkipSyncCheck')
& powershell.exe @builderArgs
if ($LASTEXITCODE -ne 0) { throw "完整文枢打包失败: $LASTEXITCODE" }
$sourceStage = Join-Path $FullOut ('WenshuIME-' + $Version)
if (-not (Test-Path $sourceStage)) { throw "完整包 stage 未生成: $sourceStage" }
New-Item -ItemType Directory -Path $Stage -Force | Out-Null
Copy-Item (Join-Path $sourceStage '*') $Stage -Recurse -Force
$sayit = Join-Path $Stage 'sayit'
New-Item -ItemType Directory -Path $sayit -Force | Out-Null
foreach ($name in @('SayIt_2.2.7_x64-setup.exe','SayIt-LICENSE.txt','配置SayIt.ps1','配置SayIt.bat')) {
  $src = Join-Path (Join-Path $PSScriptRoot 'assets') $name
  if (-not (Test-Path $src)) { throw "SayIt 资产缺失: $src" }
  Copy-Item $src (Join-Path $sayit $name) -Force
}
Copy-Item (Join-Path (Join-Path $PSScriptRoot 'assets') 'PurgeLegacyVoice.ps1') (Join-Path $Stage 'PurgeLegacyVoice.ps1') -Force
# Old Python/Qwen/llama voice artifacts must never enter the new payload.
$legacy = Get-ChildItem $Stage -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(VoiceOverlay|VoiceInput|voice-overlay|voice-input|语音输入|下载Qwen模型|voice-settings)(?:\.|$)' -or $_.Name -eq 'llama-server.exe' }
foreach ($f in $legacy) { Remove-Item $f.FullName -Force }
$legacyDir = Join-Path $Stage 'llama.cpp'; if (Test-Path $legacyDir) { Remove-Item $legacyDir -Recurse -Force }

# SayIt assets and legacy cleanup changed the payload, so rebuild both hash manifests.
function Update-Manifest($dir) {
  $files = Get-ChildItem $dir -Recurse -File | Where-Object { $_.Name -ne "SHA256SUMS.txt" -and $_.Name -ne "build-info.json" } | Sort-Object FullName
  $lines = foreach ($f in $files) { ((Get-FileHash $f.FullName -Algorithm SHA256).Hash + "  " + $f.FullName.Substring($dir.Length + 1)) }
  $lines | Set-Content -Path (Join-Path $dir "SHA256SUMS.txt") -Encoding utf8
  return @($lines).Count
}
$total = Update-Manifest $Stage
$sayitCount = Update-Manifest (Join-Path $Stage "sayit")
$infoPath = Join-Path $Stage "build-info.json"
$info = Get-Content $infoPath -Raw | ConvertFrom-Json
$info.sourceFileCount = $total
$info | ConvertTo-Json -Depth 5 | Set-Content -Path $infoPath -Encoding utf8
Write-Host ("manifest rebuilt: " + $total + " files, " + $sayitCount + " sayit entries")
if (-not $SkipZip) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  New-Item -ItemType Directory -Path $Out -Force | Out-Null
  $zip = Join-Path $Out ('WenshuIME-' + $Version + '.zip')
  if (Test-Path $zip) { Remove-Item $zip -Force }
  [IO.Compression.ZipFile]::CreateFromDirectory($Stage,$zip,[IO.Compression.CompressionLevel]::Optimal,$false)
  Write-Host ('zip: ' + $zip)
}
if (-not $SkipExe) {
  $iss = Join-Path $PSScriptRoot 'RimeVMenu.iss'
  $iscc = Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'; if (-not (Test-Path $iscc)) { $iscc = 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe' }
  if (-not (Test-Path $iscc)) { throw 'ISCC.exe not found' }
  & $iscc ("/DMyAppVersion=" + $Version) $iss
  if ($LASTEXITCODE -ne 0) { throw "ISCC failed: $LASTEXITCODE" }
  $exe = Join-Path $Out ('WenshuIME-Setup-' + $Version + '.exe')
  if (-not (Test-Path $exe)) { throw "installer not produced: $exe" }
  Write-Host ('exe: ' + $exe)
}
# 模型只保留 profile-data 那一份：交付物出完就把 stage / out-full 清掉
if (-not $KeepStage) {
  foreach ($x in @($Stage, $FullOut, (Join-Path $Root "stage"))) { if (Test-Path $x) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue } }
  Write-Host "stage/out-full cleaned (use -KeepStage to keep them)"
}
Get-ChildItem $Out -File -ErrorAction SilentlyContinue | ForEach-Object { $h=(Get-FileHash $_.FullName -Algorithm SHA256).Hash; Write-Host ("{0} {1:N1} MB sha256={2}" -f $_.Name,($_.Length/1MB),$h) }
