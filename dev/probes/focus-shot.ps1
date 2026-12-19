param(
  [string]$Keys = 'n,i,h,a,o',
  [string]$Out  = 'D:\VibeCoding\wenshu-ime\shots\shot.png',
  [switch]$Shift,
  [switch]$SkipType
)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class W {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int t, bool r);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
'@
$p = Get-Process notepad | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) { throw 'no notepad window' }
$h = $p.MainWindowHandle
[W]::ShowWindow($h, 9) | Out-Null
Start-Sleep -Milliseconds 250
[W]::MoveWindow($h, 40, 30, 1200, 520, $true) | Out-Null
[W]::BringWindowToTop($h) | Out-Null
[W]::SetForegroundWindow($h) | Out-Null
Start-Sleep -Milliseconds 500
if ($Shift) {
  [W]::keybd_event(0x10, 0, 0, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 80
  [W]::keybd_event(0x10, 0, 2, [UIntPtr]::Zero)
  Start-Sleep -Milliseconds 400
}
if (-not $SkipType) {
  [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  Start-Sleep -Milliseconds 250
  foreach ($ch in $Keys.Split(',')) { [System.Windows.Forms.SendKeys]::SendWait($ch); Start-Sleep -Milliseconds 180 }
}
Start-Sleep -Milliseconds 900
$sb = New-Object System.Text.StringBuilder 512
[W]::GetWindowText([W]::GetForegroundWindow(), $sb, 512) | Out-Null
"FG=$($sb.ToString())"
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
$g = [Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
$bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
"SHOT=$Out"
