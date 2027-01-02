$old='D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe.bak-20261206-preidfix'
Get-Item $old | Select-Object Length,LastWriteTime
$p = Start-Process -FilePath $old -ArgumentList @('--rime','C:\Users\SeanWang\AppData\Roaming\Wenshu','--mutex','MutexTestOldX') -WindowStyle Hidden -PassThru
Start-Sleep -Seconds 5
if ($p.HasExited) { Write-Host ("OLD EXITED code=" + $p.ExitCode) } else { Write-Host ("OLD ALIVE pid=" + $p.Id); Stop-Process -Id $p.Id -Force }