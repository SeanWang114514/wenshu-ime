$tests = @(
  @{ n='OLD_temp';  exe='D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe'; rime="$env:TEMP\t_old_temp" },
  @{ n='NEW_temp';  exe='D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe'; rime="$env:TEMP\t_new_temp" },
  @{ n='NEW_real';  exe='D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe'; rime='C:\Users\SeanWang\AppData\Roaming\Wenshu' }
)
foreach ($t in $tests) {
  New-Item -ItemType Directory -Force -Path $t.rime | Out-Null
  $mutex = 'Mut_' + $t.n + '_' + (Get-Random)
  $p = Start-Process -FilePath $t.exe -ArgumentList @('--rime',$t.rime,'--mutex',$mutex) -PassThru -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 5
  if ($null -eq $p) { Write-Host ($t.n + ": START FAILED") ; continue }
  if ($p.HasExited) { Write-Host ($t.n + ": EXITED code=" + $p.ExitCode) }
  else { Write-Host ($t.n + ": ALIVE pid=" + $p.Id); Stop-Process -Id $p.Id -Force }
}