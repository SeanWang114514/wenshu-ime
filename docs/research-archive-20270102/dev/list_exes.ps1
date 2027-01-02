$b='D:\VibeCoding\wenshu-ime\VMenuSettings-Wenshu.exe.bak-rust-prewatch-20261206'
if (Test-Path $b) { Get-Item $b | Select-Object Length,LastWriteTime } else { Write-Host 'no bak-rust-prewatch' }
Get-ChildItem 'D:\VibeCoding\wenshu-ime' -Filter 'VMenuSettings*' | Select-Object Name,Length,LastWriteTime
Get-ChildItem 'D:\VibeCoding\输入法' -Filter 'VMenuSettings*' -ErrorAction SilentlyContinue | Select-Object Name,Length,LastWriteTime