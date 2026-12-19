$ErrorActionPreference='Stop'
$src='D:\VibeCoding\wenshu-ime\dev\icons\wenshu-v2'
$ud='C:\Users\SeanWang\AppData\Roaming\Wenshu'
$stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
foreach ($n in @('zh.ico','en.ico','brand.ico')) {
  $dst=Join-Path $ud $n
  if (Test-Path -LiteralPath $dst) { Copy-Item -LiteralPath $dst -Destination ($dst+'.bak-'+$stamp) -Force }
  Copy-Item -LiteralPath (Join-Path $src $n) -Destination $dst -Force
}
$trayExe='D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\wenshu-tray.exe'
$trayDst='D:\VibeCoding\wenshu-ime\wenshu-tray.exe'
Copy-Item -LiteralPath $trayExe -Destination $trayDst -Force
New-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'WenshuTrayIcon' -Value ('"'+$trayDst+'"') -PropertyType String -Force | Out-Null
$w='C:\Program Files\Wenshu\WenshuServer.exe'
& $w /q | Out-Null
Start-Sleep -Milliseconds 700
Start-Process -FilePath $w -WindowStyle Hidden
Start-Sleep -Milliseconds 700
& $w /nascii | Out-Null
Start-Sleep -Milliseconds 400
$p=Get-Process -Name wenshu-tray -ErrorAction SilentlyContinue
if (-not $p) { Start-Process -FilePath $trayDst -WorkingDirectory (Split-Path $trayDst) -WindowStyle Hidden }
Start-Sleep -Milliseconds 800
'ICON_ONLY_DEPLOYED '+$stamp
Get-Process | Where-Object { $_.ProcessName -match 'WenshuServer|wenshu-tray' } | Select-Object Id,ProcessName,Path | Format-Table -AutoSize | Out-String -Width 220
