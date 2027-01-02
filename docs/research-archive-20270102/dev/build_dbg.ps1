$env:PATH = "C:\msys64\mingw64\bin;C:\Users\SeanWang\.cargo\bin;C:\Windows\system32;C:\Windows"
Set-Location D:\VibeCoding\wenshu-ime\VMenuSettingsRs
cargo +1.99.1-x86_64-pc-windows-gnu build --locked 2>&1 | Select-Object -Last 3
Write-Host "BUILD=$LASTEXITCODE"
gdb --version | Select-Object -First 1