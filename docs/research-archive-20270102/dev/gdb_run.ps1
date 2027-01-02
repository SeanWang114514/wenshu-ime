$env:PATH = "C:\msys64\mingw64\bin;C:\Windows\system32;C:\Windows"
Set-Location D:\VibeCoding\wenshu-ime\VMenuSettingsRs
$exe = "D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\debug\vmenu-settings.exe"
$d = "$env:TEMP\wenshu_gdb"; New-Item -ItemType Directory -Force -Path $d | Out-Null
gdb --batch -ex "set pagination off" -ex "run" -ex "bt 25" --args $exe --rime $d --mutex GdbTestMutex 2>&1 | Select-Object -Last 45