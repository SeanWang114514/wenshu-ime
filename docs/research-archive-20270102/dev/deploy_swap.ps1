$dst = 'D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe'
$src = 'D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe'
Copy-Item $dst ($dst + '.bak-20261206-preidfix') -Force
Get-Process VMenuSettings-Wenshu -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Milliseconds 800
Copy-Item $src $dst -Force
Write-Host ("copied: " + (Get-Item $dst).Length)
Start-Sleep -Seconds 4
$p = Get-Process VMenuSettings-Wenshu -ErrorAction SilentlyContinue
if ($null -eq $p) { Write-Host "NOT RUNNING after copy" } else { Write-Host ("RUNNING pid=" + $p.Id + " start=" + $p.StartTime) }