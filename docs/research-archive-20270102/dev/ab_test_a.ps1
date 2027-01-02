Set-Location D:\VibeCoding\wenshu-ime\VMenuSettingsRs
$env:PATH = "C:\msys64\mingw64\bin;C:\Users\SeanWang\.cargo\bin;C:\Windows\system32;C:\Windows"
cargo +1.99.1-x86_64-pc-windows-gnu build --locked --release 2>&1 | Select-Object -Last 3
$d="$env:TEMP\wenshu_v_a"; New-Item -ItemType Directory -Force -Path $d | Out-Null
$p = Start-Process -FilePath "D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe" -ArgumentList @('--rime',$d,'--mutex','VerifyMutA') -PassThru
Start-Sleep -Seconds 5
$alive = -not $p.HasExited
Write-Host "ALIVE_A=$alive"
if (-not $alive) { Write-Host ("ExitCode=" + $p.ExitCode) } else { Stop-Process -Id $p.Id -Force }