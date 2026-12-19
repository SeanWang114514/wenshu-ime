param(
  [int]$IntervalSec = 3
)
# ASCII-only on purpose: PowerShell 5.1 reads BOM-less UTF-8 as ANSI.
$ErrorActionPreference = 'SilentlyContinue'
$created = $false
$singleton = New-Object System.Threading.Mutex($true, 'WenshuStackWatchdog_SingleInstance', [ref]$created)
if (-not $created) { exit 0 }
$log = Join-Path $env:APPDATA 'Wenshu\stack-watchdog.log'
function Log($msg) {
  $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $msg
  Add-Content -LiteralPath $log -Value $line -Encoding UTF8
}
function Ensure-Proc($name, $exe, $workdir) {
  $p = Get-CimInstance Win32_Process -Filter ("Name='" + $name + "'") | Where-Object { $_.ExecutablePath -eq $exe }
  if ($p) { return }
  if (-not (Test-Path -LiteralPath $exe)) { Log ('MISSING ' + $exe); return }
  try {
    $np = Start-Process -FilePath $exe -WorkingDirectory $workdir -PassThru
    Log ('START ' + $name + ' pid=' + $np.Id)
  } catch { Log ('FAIL ' + $name + ' : ' + $_.Exception.Message) }
}
Log 'watchdog started'
while ($true) {
  Ensure-Proc 'WenshuServer.exe' 'C:\Program Files\Wenshu\WenshuServer.exe' 'C:\Program Files\Wenshu'
  Ensure-Proc 'VoiceOverlay.exe' 'D:\VibeCoding\wenshu-ime\VoiceOverlay.exe' 'D:\VibeCoding\wenshu-ime'
  Ensure-Proc 'wenshu-tray.exe' 'D:\VibeCoding\wenshu-ime\wenshu-tray.exe' 'D:\VibeCoding\wenshu-ime'
  Start-Sleep -Seconds $IntervalSec
}