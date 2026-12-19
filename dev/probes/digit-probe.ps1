param([string]$Keys='1', [string]$File='C:\Users\SeanWang\AppData\Local\Temp\wstest.txt')
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class G {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int t, bool r);
}
'@
$p = Get-Process notepad | Where-Object { $_.MainWindowTitle -like '*wstest*' } | Select-Object -First 1
if (-not $p) { throw 'wstest window not found' }
$h = $p.MainWindowHandle
[G]::ShowWindow($h, 9) | Out-Null
[G]::MoveWindow($h, 40, 30, 1200, 520, $true) | Out-Null
[G]::BringWindowToTop($h) | Out-Null
[G]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 600
[System.Windows.Forms.SendKeys]::SendWait('{ESC}')
Start-Sleep -Milliseconds 300
foreach ($ch in $Keys.Split(',')) { [System.Windows.Forms.SendKeys]::SendWait($ch); Start-Sleep -Milliseconds 170 }
Start-Sleep -Milliseconds 500
[System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
Start-Sleep -Milliseconds 400
[System.Windows.Forms.SendKeys]::SendWait('^s')
Start-Sleep -Milliseconds 900
'SAVED'
