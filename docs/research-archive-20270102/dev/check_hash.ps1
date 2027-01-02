$src='D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe'
$dst='D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe'
Get-FileHash $src -Algorithm SHA256 | Select-Object -ExpandProperty Hash
Get-FileHash $dst -Algorithm SHA256 | Select-Object -ExpandProperty Hash
$p = Get-Process VMenuSettings-Wenshu -ErrorAction SilentlyContinue
if ($null -eq $p) { Write-Host 'PROC: not running' } else { Write-Host ("PROC: pid=" + $p.Id + " start=" + $p.StartTime) }