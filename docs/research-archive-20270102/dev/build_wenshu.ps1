Set-Location D:\VibeCoding\wenshu-ime\VMenuSettingsRs
$env:PATH = "C:\msys64\mingw64\bin;C:\Users\SeanWang\.cargo\bin;C:\Windows\system32;C:\Windows;C:\Windows\System32\Wbem"
cargo +1.99.1-x86_64-pc-windows-gnu build --locked --release 2>&1 | Select-Object -Last 30
Write-Host "BUILD_EXIT=$LASTEXITCODE"
Get-Item "D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe" -ErrorAction SilentlyContinue | Select-Object FullName,Length,LastWriteTime