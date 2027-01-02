$old = $env:PATH
$env:PATH = "C:\msys64\mingw64\bin;C:\Windows\system32;C:\Windows"
& "C:\msys64\mingw64\lib\gcc\x86_64-w64-mingw32\16.2.0\cc1.exe" --version
Write-Host "cc1exit=$LASTEXITCODE"
Set-Location D:\VibeCoding\wenshu-ime\VMenuSettingsRs
& gcc -E -xc -DRC_INVOKED -I. app.rc > "$env:TEMP\pp3.txt" 2> "$env:TEMP\pp3.err"
Write-Host "gccexit=$LASTEXITCODE"
Get-Content "$env:TEMP\pp3.txt" -ErrorAction SilentlyContinue | Select-Object -First 5
Get-Content "$env:TEMP\pp3.err" -ErrorAction SilentlyContinue | Select-Object -First 10
$env:PATH = $old