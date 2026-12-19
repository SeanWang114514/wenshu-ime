param(
  [string]$Source = 'D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe'
)
$ErrorActionPreference = 'Stop'
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $PSCommandPath + '"'))
  Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs | Out-Null
  exit
}
if (-not (Test-Path -LiteralPath $Source)) { throw ('Missing source exe: ' + $Source) }
$expected = (Get-FileHash -LiteralPath $Source -Algorithm SHA256).Hash
Write-Host ('Source SHA-256: ' + $expected)
$watchers = Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^powershell' -and $_.CommandLine -like '*vmenu-watcher-wenshu.ps1*' -and $_.CommandLine -like '*Program Files\Wenshu*' }
foreach ($w in $watchers) { Write-Host ('Stop watcher ' + $w.ProcessId); Stop-Process -Id $w.ProcessId -Force -ErrorAction SilentlyContinue }
Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'VMenuSettings*' -and $_.ExecutablePath -like 'C:\Program Files\Wenshu\*' } | ForEach-Object {
  Write-Host ('Stop GUI ' + $_.ProcessId + ' ' + $_.Name)
  Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Milliseconds 800
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$targets = @(
  'C:\Program Files\Wenshu\VMenuSettings-Wenshu.exe',
  'C:\Program Files\Wenshu\VMenuSettings.exe'
)
foreach ($target in $targets) {
  $dir = Split-Path -Parent $target
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  if (Test-Path -LiteralPath $target) { Copy-Item -LiteralPath $target -Destination ($target + '.bak-' + $stamp) -Force }
  Copy-Item -LiteralPath $Source -Destination $target -Force
  $actual = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
  if ($actual -ne $expected) { throw ('Hash mismatch after copy: ' + $target) }
  Write-Host ('Updated ' + $target + ' ' + $actual)
}
Write-Host 'Program Files settings entry points now use the latest build.'
Write-Host 'You can close this window and open 文枢设置 again.'
