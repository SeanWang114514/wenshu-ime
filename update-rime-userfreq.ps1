param([string]$Source)

$ErrorActionPreference = 'Stop'

function Test-IsAdmin {
  return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$installedRoot = $null
foreach ($candidate in @($PSScriptRoot, (Join-Path $env:ProgramFiles 'Wenshu'))) {
  if ((Test-Path -LiteralPath (Join-Path $candidate 'WenshuServer.exe')) -and (Test-Path -LiteralPath (Join-Path $candidate 'rime.dll'))) {
    $installedRoot = $candidate
    break
  }
}
if (-not $installedRoot) { $installedRoot = Join-Path $env:ProgramFiles 'Wenshu' }

$target = Join-Path $installedRoot 'rime.dll'
$targetFull = [IO.Path]::GetFullPath($target)
$packagedSource = Join-Path (Split-Path -Parent $PSScriptRoot) 'bin\rime.dll'
$sourceProvided = [bool]$Source
if (-not $sourceProvided -and (Test-Path -LiteralPath $packagedSource)) {
  $packagedFull = [IO.Path]::GetFullPath($packagedSource)
  if ($packagedFull -ne $targetFull) {
    $Source = $packagedSource
    $sourceProvided = $true
  }
}
if (-not $Source -and (Test-Path -LiteralPath $target)) { $Source = $target }
if (-not $Source -or -not (Test-Path -LiteralPath $Source -PathType Leaf)) {
  throw ('找不到 rime 引擎：' + $target + '。请先安装文枢，或用 -Source 指定 rime.dll。')
}

$sourceFull = [IO.Path]::GetFullPath($Source)
if ($sourceFull -ne $targetFull) {
  if (-not (Test-IsAdmin)) {
    $arg = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Source "' + $sourceFull + '"'
    Start-Process -FilePath 'powershell.exe' -ArgumentList $arg -Verb RunAs
    exit
  }
  Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Copy-Item -LiteralPath $sourceFull -Destination $targetFull -Force
}

$hash = (Get-FileHash -LiteralPath $targetFull -Algorithm SHA256).Hash
Write-Host ('已就位 rime 引擎：' + $targetFull)
Write-Host ('SHA-256 ' + $hash)
$server = Join-Path $installedRoot 'WenshuServer.exe'
if (Test-Path -LiteralPath $server) {
  if (-not (Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $server -WorkingDirectory $installedRoot
  }
} else {
  Write-Warning ('未找到 WenshuServer.exe：' + $server)
}
