# Idempotent guard for Wenshu IME server: start if absent, then force Chinese mode.
$ErrorActionPreference = 'Stop'
$exe = 'C:\Program Files\Wenshu\WenshuServer.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "WenshuServer.exe not found: $exe" }
$proc = Get-CimInstance Win32_Process -Filter "Name = 'WenshuServer.exe'" | Where-Object { $_.ExecutablePath -eq $exe }
if (-not $proc) {
    Start-Process -FilePath $exe
    Start-Sleep -Seconds 2
    $proc = Get-CimInstance Win32_Process -Filter "Name = 'WenshuServer.exe'" | Where-Object { $_.ExecutablePath -eq $exe }
    if (-not $proc) { throw 'WenshuServer.exe failed to start' }
    Write-Output ('Started WenshuServer PID=' + ($proc.ProcessId -join ','))
} else {
    Write-Output ('WenshuServer already running PID=' + ($proc.ProcessId -join ','))
}
$mode = Start-Process -FilePath $exe -ArgumentList '/nascii' -Wait -PassThru -WindowStyle Hidden
if ($mode.ExitCode -ne 0) { throw "WenshuServer.exe /nascii failed with exit code $($mode.ExitCode)" }
Write-Output 'Chinese mode (/nascii) applied successfully.'
