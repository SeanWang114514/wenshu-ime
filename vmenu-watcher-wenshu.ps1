param(
  [string]$RimeDir = '',
  [int]$IntervalMs = 500
)
# Wenshu v-menu settings watcher. ASCII-only on purpose (PowerShell 5.1 BOM-less UTF-8).
if (-not $RimeDir) { $RimeDir = $env:RIME_DIR }
if (-not $RimeDir) {
  try {
    $reg = Get-ItemProperty -Path 'HKCU:\Software\Wenshu\IME' -Name RimeUserDir -ErrorAction Stop
    if ($reg.RimeUserDir) { $RimeDir = $reg.RimeUserDir }
  } catch {}
}
if (-not $RimeDir) { $RimeDir = Join-Path $env:APPDATA 'Wenshu' }
$ErrorActionPreference = 'SilentlyContinue'
$single = New-Object System.Threading.Mutex($false, 'WenshuVMenuWatcher')
$first = $false
try { $first = $single.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $first = $true }
catch { $first = $false }
if (-not $first) { exit 0 }
$flag = Join-Path $RimeDir 'open-settings.flag'
$exe = Join-Path $PSScriptRoot 'VMenuSettings.exe'
if (-not (Test-Path -LiteralPath $exe)) {
  Write-Host "Wenshu vmenu watcher: GUI exe not found: $exe"
  exit 1
}
while ($true) {
  $alive = $false
  try {
    $m = [System.Threading.Mutex]::OpenExisting('WenshuVMenuSettingsGui')
    $m.Dispose()
    $alive = $true
  } catch { $alive = $false }
  if (-not $alive) {
    # RimeDir 含空格时必须自己带引号：Start-Process 的 -ArgumentList 数组只按空格拼接。
    $args = @('--rime', ('"' + $RimeDir + '"'), '--mutex', 'WenshuVMenuSettingsGui')
    if (Test-Path -LiteralPath $flag) { $args += '--show' }
    Start-Process -FilePath $exe -ArgumentList $args -WindowStyle Hidden
    Start-Sleep -Seconds 3
  }
  Start-Sleep -Milliseconds $IntervalMs
}
