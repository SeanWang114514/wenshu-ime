param(
  [string]$SourceRoot = 'D:\VibeCoding\wenshu-fix-20270102',
  [string]$Native = 'D:\wenshu-native-topn\runtime-1.1.10'
)
$ErrorActionPreference = 'Stop'
$program = 'C:\Program Files\Wenshu'
$profile = Join-Path $env:APPDATA 'Wenshu'
$backup = Join-Path 'D:\VibeCoding\微信输入法逆向\backup' ('general-fix-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$evidence = 'D:\VibeCoding\微信输入法逆向\output\general-fix-20270102\deployment.json'
$stamp = Get-Date -Format 'yyyyMMddHHmmss'
$entries = @()
foreach ($name in @('rime.dll','WenshuServer.exe','wenshu.dll','wenshux64.dll')) {
  $entries += @{ Source=(Join-Path $Native $name); Target=(Join-Path $program $name); Backup=('program\' + $name) }
}
foreach ($name in @('prediction_capture.lua','prediction_filter.lua')) {
  $entries += @{ Source=(Join-Path $SourceRoot ('rime-sandbox\lua\' + $name)); Target=(Join-Path $profile ('lua\' + $name)); Backup=('lua\' + $name) }
}
foreach ($name in @('install.ps1','verify-install.ps1')) {
  $entries += @{ Source=(Join-Path $SourceRoot ('packaging\scripts\' + $name)); Target=(Join-Path $program $name); Backup=('program\' + $name) }
}
$protected = @((Join-Path $profile 'rime_ice.custom.yaml'), (Join-Path $profile 'build\rime_ice.schema.yaml'),
  (Join-Path $profile 'nova_lm\gpt2.gguf'), (Join-Path $profile 'nova_lm\charmap.tsv'))
$protectedBefore = @{}
foreach ($path in $protected) { $protectedBefore[$path] = (Get-FileHash -LiteralPath $path).Hash }
$lock = Get-Content -LiteralPath (Join-Path $SourceRoot 'packaging\native-runtime.lock.json') -Raw | ConvertFrom-Json
foreach ($file in $lock.files) {
  if ((Get-FileHash -LiteralPath (Join-Path $Native $file.name)).Hash.ToLowerInvariant() -ne $file.sha256) { throw ('Native source mismatch: ' + $file.name) }
}
New-Item -ItemType Directory -Path $backup -Force | Out-Null
foreach ($entry in $entries) {
  $saved = Join-Path $backup $entry.Backup
  New-Item -ItemType Directory -Path (Split-Path -Parent $saved) -Force | Out-Null
  Copy-Item -LiteralPath $entry.Target -Destination $saved
  $entry.OldHash = (Get-FileHash -LiteralPath $entry.Target).Hash
  $entry.NewHash = (Get-FileHash -LiteralPath $entry.Source).Hash
  $entry.Staged = $entry.Target + '.new-' + $stamp
  Copy-Item -LiteralPath $entry.Source -Destination $entry.Staged
}
$manifest = @{ Date=(Get-Date).ToString('o'); Backup=$backup; Files=$entries; ProtectedBefore=$protectedBefore }
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $backup 'manifest.json') -Encoding utf8
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WenshuDeployIdle {
  [StructLayout(LayoutKind.Sequential)] public struct LastInput { public uint Size; public uint Tick; }
  [DllImport("user32.dll")] private static extern bool GetLastInputInfo(ref LastInput input);
  public static uint Milliseconds() {
    LastInput input = new LastInput(); input.Size = (uint)Marshal.SizeOf(input);
    if (!GetLastInputInfo(ref input)) throw new InvalidOperationException("GetLastInputInfo");
    return unchecked((uint)Environment.TickCount - input.Tick);
  }
}
'@
if ([WenshuDeployIdle]::Milliseconds() -lt 5000) { throw 'Recent user input; deployment not started. Staged files and backup retained.' }
$server = Join-Path $program 'WenshuServer.exe'
$oldProcesses = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $server })
function Replace-File([string]$source, [string]$target) {
  try { [IO.File]::Replace($source, $target, [NullString]::Value) }
  catch [IO.IOException] {
    $retired = $target + '.before-general-fix-' + $stamp + '-' + [guid]::NewGuid().ToString('N')
    [IO.File]::Move($target, $retired)
    try { [IO.File]::Move($source, $target) }
    catch { [IO.File]::Move($retired, $target); throw }
  }
}
try {
  foreach ($process in $oldProcesses) { Stop-Process -Id $process.Id; $process.WaitForExit(5000) | Out-Null }
  foreach ($entry in $entries) {
    if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.OldHash) { throw ('Concurrent change: ' + $entry.Target) }
    Replace-File $entry.Staged $entry.Target
    if ((Get-FileHash -LiteralPath $entry.Target).Hash -ne $entry.NewHash) { throw ('Write mismatch: ' + $entry.Target) }
  }
  Start-Process -FilePath $server -WindowStyle Hidden
  Start-Sleep -Seconds 2
  $running = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $server })
  if ($running.Count -ne 1) { throw ('Unexpected server count: ' + $running.Count) }
  foreach ($path in $protected) {
    if ((Get-FileHash -LiteralPath $path).Hash -ne $protectedBefore[$path]) { throw ('Protected file changed: ' + $path) }
  }
  $manifest.Status = 'deployed'
  $manifest.OldPids = @($oldProcesses.Id)
  $manifest.NewPid = $running[0].Id
  $manifest.NewStart = $running[0].StartTime.ToString('o')
  $manifest.ProtectedUnchanged = $true
} catch {
  $failure = $_
  $manifest.Status = 'failed'
  $manifest.Error = $_.Exception.Message
  foreach ($process in @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $server })) { Stop-Process -Id $process.Id }
  $rollbackErrors = @()
  foreach ($entry in $entries) {
    try {
      $temporary = $entry.Target + '.rollback-' + $stamp
      Copy-Item -LiteralPath (Join-Path $backup $entry.Backup) -Destination $temporary
      Replace-File $temporary $entry.Target
    } catch { $rollbackErrors += $_.Exception.Message }
  }
  $manifest.RollbackErrors = $rollbackErrors
  Start-Process -FilePath $server -WindowStyle Hidden
  $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $evidence -Encoding utf8
  throw $failure
}
$manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $evidence -Encoding utf8
Write-Output ($manifest | ConvertTo-Json -Depth 6)
