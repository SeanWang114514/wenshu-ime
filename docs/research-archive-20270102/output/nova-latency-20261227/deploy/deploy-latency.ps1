$ErrorActionPreference = 'Stop'
$base = 'D:\VibeCoding\wenshu-package\deploy-1.1.6'
$elevated = Join-Path $base 'deploy-latency-elevated.ps1'
$p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $elevated + '"'))
Write-Output ("elevated_exit=" + $p.ExitCode)
$dll = 'C:\Program Files\Wenshu\rime.dll'
Write-Output ("program rime.dll " + (Get-FileHash -LiteralPath $dll -Algorithm SHA256).Hash)
Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Select-Object Id, ProcessName, StartTime, Path | Format-Table -AutoSize
if ($p.ExitCode -ne 0) { exit 1 }
