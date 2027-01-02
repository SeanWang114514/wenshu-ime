Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*vmenu-watcher-wenshu*' } | ForEach-Object { Write-Host ("watcher pid=" + $_.ProcessId); Stop-Process -Id $_.ProcessId -Force }
Start-Sleep -Milliseconds 500
Get-Process VMenuSettings-Wenshu -ErrorAction SilentlyContinue | ForEach-Object { Write-Host ("kill exe pid=" + $_.Id); Stop-Process -Id $_.Id -Force }
Start-Sleep -Milliseconds 800
Copy-Item 'D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe' 'D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe' -Force
Get-FileHash 'D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe' -Algorithm SHA256 | Select-Object -ExpandProperty Hash
$p = Start-Process -FilePath 'D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe' -ArgumentList @('--rime','C:\Users\SeanWang\AppData\Roaming\Wenshu','--mutex','WenshuVMenuSettingsGui') -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 5
if ($p.HasExited) { Write-Host ("EXE EXITED code=" + $p.ExitCode) } else { Write-Host ("EXE ALIVE pid=" + $p.Id) }