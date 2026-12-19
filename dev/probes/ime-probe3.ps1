param([string]$Keys='1', [string]$Out='', [string]$ResultName='probe-out.txt')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class Fg {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool f);
  [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
}
'@
$log = Join-Path $env:TEMP $ResultName
function L($m) { Add-Content -Path $log -Value $m }

$form = New-Object Windows.Forms.Form
$form.Text = 'IME PROBE'
$form.Width = 900; $form.Height = 240
$form.StartPosition = 'Manual'
$form.Left = 120; $form.Top = 120
$form.TopMost = $true
$tb = New-Object Windows.Forms.TextBox
$tb.Multiline = $true
$tb.Dock = 'Fill'
$tb.Font = New-Object Drawing.Font('Microsoft YaHei UI', 16)
$form.Controls.Add($tb)

$t1 = New-Object Windows.Forms.Timer
$t1.Interval = 800
$t1.Add_Tick({
  $t1.Stop()
  $h = $form.Handle
  $fg = [Fg]::GetForegroundWindow()
  $pid1 = 0
  $tFg = [Fg]::GetWindowThreadProcessId($fg, [ref]$pid1)
  $tMe = [Fg]::GetCurrentThreadId()
  [Fg]::AttachThreadInput($tMe, $tFg, $true) | Out-Null
  [Fg]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)
  [Fg]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
  [Fg]::BringWindowToTop($h) | Out-Null
  [Fg]::SetForegroundWindow($h) | Out-Null
  [Fg]::AttachThreadInput($tMe, $tFg, $false) | Out-Null
  Start-Sleep -Milliseconds 400
  $form.Activate()
  $tb.Focus()
  Start-Sleep -Milliseconds 300
  L ('FG_IS_FORM=' + ([Fg]::GetForegroundWindow() -eq $h))
  foreach ($ch in $Keys.Split(',')) {
    try { [System.Windows.Forms.SendKeys]::SendWait($ch) } catch { L ('SENDERR ' + $_.Exception.Message) }
    Start-Sleep -Milliseconds 200
  }
})
$t2 = New-Object Windows.Forms.Timer
$t2.Interval = 3200
$t2.Add_Tick({
  $t2.Stop()
  if ($Out -ne '') {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
    $bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
  }
  L ('TEXT_LEN=' + $tb.Text.Length)
  L ('TEXT_RAW=' + $tb.Text)
  $form.Close()
})
$form.Add_Shown({ $t1.Start(); $t2.Start() })
[System.Windows.Forms.Application]::Run($form)
