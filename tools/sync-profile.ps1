# sync-profile.ps1 -- 把真实的 Rime 用户目录快照进仓库 rime-sandbox\（只同步配置/词库/lua）。
#
# 为什么要这个脚本：安装包 builder 从仓库取 profile，仓库过期就会打出「功能缺失但
# 安装成功」的包。这里用 SHA256 逐文件比较，只报告差异，不猜。
#
# 用法：
#   powershell -File tools\sync-profile.ps1 -Check     # 只检查，有漂移 exit 1
#   powershell -File tools\sync-profile.ps1            # 同步（覆盖仓库副本）
#   powershell -File tools\sync-profile.ps1 -Source "C:\path\to\profile"
#
# 源目录解析顺序：-Source -> $env:RIME_PROFILE -> %APPDATA%\Wenshu -> %APPDATA%\Rime
param(
  [string]$Source,
  [switch]$Check,
  [switch]$Prune,     # 删除仓库里源目录已不存在的文件（默认只报告）
  [switch]$IncludeData, # 连词库/模型等大数据一起同步（默认只同步代码与配置）
  [switch]$Force,     # 仓库副本比源更新时也覆盖（默认跳过并告警）
  [switch]$Quiet      # 只输出汇总（给 build-package 调用）
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $repoRoot 'rime-sandbox'

function Resolve-ProfileSource {
  param([string]$Explicit)
  $candidates = @()
  if ($Explicit) { $candidates += $Explicit }
  if ($env:RIME_PROFILE) { $candidates += $env:RIME_PROFILE }
  $candidates += (Join-Path $env:APPDATA 'Wenshu')
  $candidates += (Join-Path $env:APPDATA 'Rime')
  foreach ($c in $candidates) {
    if (-not $c) { continue }
    if (-not (Test-Path $c)) { continue }
    if ((Test-Path (Join-Path $c 'default.yaml')) -or (Test-Path (Join-Path $c 'lua'))) {
      return (Resolve-Path $c).Path
    }
  }
  throw ("找不到 Rime 用户目录（试过: " + ($candidates -join ', ') + "）；用 -Source 显式指定")
}

# 运行时产物 / 隐私 / 大文件：永不同步进仓库
$skipDirs = @('build', '__pycache__', 'llama.cpp', 'backup')
$skipDirPatterns = @('*.userdb', 'backup-*')
$skipFiles = @(
  'installation.yaml', 'user.yaml', 'clipboard-cache.txt', 'user_freq.txt',
  'user_freq.txt.tmp', 'open-settings.flag', 'lua-probe.txt', 'panel-probe.txt',
  'quality-probe.log', 'nova-debug.txt', 'mic-devices.txt', 'voice-settings.txt'
)
$skipFilePatterns = @('*.log', '*.bak*', '*.save_full', '*.pre-*', '*.tmp', '*.userdb',
                      '*.userdb-wal', '*.userdb-shm', '*.gguf', '*.pyc', '*.zip')

function Test-Skipped {
  param([string]$RelPath)
  $parts = $RelPath -split '[\\/]'
  for ($i = 0; $i -lt $parts.Length - 1; $i++) {
    $name = $parts[$i]
    if ($skipDirs -contains $name) { return $true }
    foreach ($p in $skipDirPatterns) { if ($name -like $p) { return $true } }
  }
  $leaf = $parts[-1]
  if ($skipFiles -contains $leaf) { return $true }
  foreach ($p in $skipFilePatterns) { if ($leaf -like $p) { return $true } }
  return $false
}

$src = Resolve-ProfileSource -Explicit $Source
Write-Host ("profile source: " + $src)
Write-Host ("repo snapshot : " + $dest)

# 大数据（词库 / 模型 / 超大词表）不进 git，由 build-package.ps1 的 DataRoot 提供
$dataExcludeNames = @('nova_lexicon.txt', 'predict-bigram.txt', 'essay.txt')
function Test-DataFile {
  param([System.IO.FileInfo]$File)
  if ($dataExcludeNames -contains $File.Name) { return $true }
  if ($File.Extension -eq '.gguf') { return $true }
  if ($File.Length -gt 256KB) { return $true }
  return $false
}

$srcFiles = @{}
$dataSkipped = New-Object System.Collections.Generic.List[string]
Get-ChildItem $src -Recurse -File -Force | ForEach-Object {
  $rel = $_.FullName.Substring($src.Length + 1)
  if (Test-Skipped $rel) { return }
  if (-not $IncludeData -and (Test-DataFile $_)) { $dataSkipped.Add($rel); return }
  $srcFiles[$rel] = $_.FullName
}

$added = New-Object System.Collections.Generic.List[string]
$changed = New-Object System.Collections.Generic.List[string]
$newerInRepo = New-Object System.Collections.Generic.List[string]
$same = 0

foreach ($rel in ($srcFiles.Keys | Sort-Object)) {
  $target = Join-Path $dest $rel
  $srcPath = $srcFiles[$rel]
  if (-not (Test-Path $target)) {
    $added.Add($rel)
    if (-not $Check) {
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
      Copy-Item $srcPath $target -Force
    }
    continue
  }
  $a = (Get-FileHash $srcPath -Algorithm SHA256).Hash
  $b = (Get-FileHash $target -Algorithm SHA256).Hash
  if ($a -eq $b) { $same++; continue }
  $repoNewer = (Get-Item $target).LastWriteTime -gt (Get-Item $srcPath).LastWriteTime.AddSeconds(60)
  if ($repoNewer -and -not $Force) {
    $newerInRepo.Add($rel)
    continue
  }
  $changed.Add($rel)
  if (-not $Check) { Copy-Item $srcPath $target -Force }
}

$destOnly = New-Object System.Collections.Generic.List[string]
if (Test-Path $dest) {
  Get-ChildItem $dest -Recurse -File -Force | ForEach-Object {
    $rel = $_.FullName.Substring($dest.Length + 1)
    if (Test-Skipped $rel) { return }
    if (-not $srcFiles.ContainsKey($rel)) { $destOnly.Add($rel) }
  }
}

Write-Host ([string]::Format("files: {0} code/config, {1} same, {2} new, {3} changed, {4} repo-newer, {5} data-skipped, {6} repo-only",
  $srcFiles.Count, $same, $added.Count, $changed.Count, $newerInRepo.Count, $dataSkipped.Count, $destOnly.Count))
if (-not $Quiet) {
  foreach ($r in $added) { Write-Host ("  + " + $r) }
  foreach ($r in $changed) { Write-Host ("  ~ " + $r) }
}
foreach ($r in $newerInRepo) { Write-Host ("  ! " + $r + " (仓库副本更新，跳过；确认无误可加 -Force)") -ForegroundColor Yellow }
if ($dataSkipped.Count) { Write-Host ("  . 大数据未同步 " + $dataSkipped.Count + " 个（-IncludeData 可包含）") }
foreach ($r in $destOnly) {
  if (-not $Quiet) { Write-Host ("  = " + $r + " (只在仓库里)") }
  if ($Prune -and -not $Check) { Remove-Item (Join-Path $dest $r) -Force }
}

if ($Check) {
  if ($added.Count -or $changed.Count) {
    Write-Host "DRIFT: 仓库 profile 与真实用户目录不一致，先跑 tools\sync-profile.ps1 再打包" -ForegroundColor Yellow
    exit 1
  }
  Write-Host "no drift"
  exit 0
}
Write-Host "synced"
