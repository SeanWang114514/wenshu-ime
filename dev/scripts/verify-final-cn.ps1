$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName Microsoft.VisualBasic
Remove-Item 'D:\VibeCoding\wenshu-ime\dev\temp\ime-test-result2.txt' -Force -ErrorAction SilentlyContinue
& 'C:\Program Files\Wenshu\WenshuServer.exe' /nascii | Out-Null
Start-Sleep -Milliseconds 400
$p=Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-STA','-File','D:\VibeCoding\wenshu-ime\dev\temp\ime-test-form2.ps1' -PassThru
Start-Sleep -Seconds 2
$child=Get-Content 'D:\VibeCoding\wenshu-ime\dev\temp\ime-test-pid.txt' -ErrorAction SilentlyContinue
if ($child) { [Microsoft.VisualBasic.Interaction]::AppActivate([int]$child); Start-Sleep -Milliseconds 400; [System.Windows.Forms.SendKeys]::SendWait('nihao') }
Start-Sleep -Seconds 5
'FINAL_CN='+(Get-Content 'D:\VibeCoding\wenshu-ime\dev\temp\ime-test-result2.txt' -ErrorAction SilentlyContinue)
