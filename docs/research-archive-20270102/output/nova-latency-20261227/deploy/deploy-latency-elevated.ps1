$ErrorActionPreference = 'Stop'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$base = 'D:\VibeCoding\wenshu-package\deploy-1.1.6'
$log = Join-Path $base 'deploy-latency-elevated.log'
Start-Transcript -Path $log -Force | Out-Null
$src = Join-Path $base 'rime-980605D9.dll'
$dst = 'C:\Program Files\Wenshu\rime.dll'
$expected = '980605D9E5676BA7E3DC199D0B50E6AABC8093E0F061026804224F0BDEA9828B'
$backup = Join-Path $base ('backup-rime-' + $stamp)
New-Item -ItemType Directory -Force -Path $backup | Out-Null
try {
  if (-not (Test-Path -LiteralPath $src)) { throw 'source dll missing' }
  $srcHash = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash
  Write-Output ("source rime.dll " + $srcHash)
  if ($srcHash -ne $expected) { throw 'source dll hash mismatch' }
  if (Test-Path -LiteralPath $dst) {
    Copy-Item -LiteralPath $dst -Destination (Join-Path $backup 'rime.dll') -Force
    Write-Output ("backup rime.dll " + (Get-FileHash -LiteralPath (Join-Path $backup 'rime.dll') -Algorithm SHA256).Hash)
  }
  for ($i = 0; $i -lt 5; $i++) {
    $procs = Get-Process -Name WenshuServer -ErrorAction SilentlyContinue
    if (-not $procs) { break }
    foreach ($p in $procs) {
      try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { }
    }
    Start-Sleep -Milliseconds 500
  }
  $left = Get-Process -Name WenshuServer -ErrorAction SilentlyContinue
  if ($left) { throw ('WenshuServer still running: ' + ($left.Id -join ',')) }
  Copy-Item -LiteralPath $src -Destination $dst -Force
  $h = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
  Write-Output ("installed rime.dll " + $h)
  if ($h -ne $expected) { throw 'installed dll hash mismatch' }
  $wmi = [wmiclass]'Win32_Process'
  $r = $wmi.Create('"C:\Program Files\Wenshu\WenshuServer.exe"', 'C:\Program Files\Wenshu')
  Write-Output ("start WenshuServer rc=" + $r.ReturnValue + " pid=" + $r.ProcessId)
  if ($r.ReturnValue -ne 0) { throw ('Win32_Process.Create failed: ' + $r.ReturnValue) }
  Start-Sleep -Milliseconds 1500
  Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Select-Object Id, ProcessName, StartTime, Path | Format-Table -AutoSize | Out-String | Write-Output
  Write-Output 'DEPLOY_LATENCY_OK'
} catch {
  Write-Output ('DEPLOY_LATENCY_FAIL ' + $_.Exception.Message)
  exit 1
} finally {
  Stop-Transcript | Out-Null
}
