param()
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class E2E {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr LoadKeyboardLayout(string id, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr ActivateKeyboardLayout(IntPtr hkl, uint flags);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint map);
  [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint tid);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool alt);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
}
"@
$VK = @{ n=0x4E; i=0x49; h=0x48; a=0x41; o=0x4F; space=0x20; esc=0x1B }
$hkl = [E2E]::LoadKeyboardLayout("00000804", 1)
[E2E]::ActivateKeyboardLayout($hkl, 0) | Out-Null
"HKL=0x$('{0:X8}' -f [int64]$hkl)"
$form = New-Object System.Windows.Forms.Form
$form.Text = "Wenshu E2E"
$form.StartPosition = "CenterScreen"
$form.Width = 520; $form.Height = 240
$tb = New-Object System.Windows.Forms.TextBox
$tb.Dock = [System.Windows.Forms.DockStyle]::Fill
$tb.Multiline = $true
$tb.Font = New-Object System.Drawing.Font("Microsoft YaHei", 18)
$form.Controls.Add($tb)
$form.TopMost = $true
$form.Add_Shown({ $form.Activate(); $tb.Focus() })
$form.Show()
function Pump([int]$ms){ $end=[DateTime]::Now.AddMilliseconds($ms); while([DateTime]::Now -lt $end){ [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 } }
Pump 600
$fg=[E2E]::GetForegroundWindow(); $sb0=New-Object Text.StringBuilder 256; [E2E]::GetWindowText($fg,$sb0,256)|Out-Null; "FG_BEFORE=" + $sb0.ToString()
$tidMe=[E2E]::GetWindowThreadProcessId($form.Handle,[ref]([uint32]0)); $pid2=0; $tidFg=[E2E]::GetWindowThreadProcessId($fg,[ref]$pid2)
[E2E]::AttachThreadInput($tidMe,$tidFg,$true) | Out-Null
[E2E]::SwitchToThisWindow($form.Handle,$true)
[E2E]::SetForegroundWindow($form.Handle) | Out-Null
[E2E]::AttachThreadInput($tidMe,$tidFg,$false) | Out-Null
$tb.Focus(); Pump 300
"FG_IS_FORM=" + ([E2E]::GetForegroundWindow() -eq $form.Handle)
$fg=[E2E]::GetForegroundWindow(); $pid2=0; $tid=[E2E]::GetWindowThreadProcessId($fg,[ref]$pid2)
"FG_HKL=0x$('{0:X8}' -f [int64][E2E]::GetKeyboardLayout($tid))"
function Tap([byte]$vk){ $sc=[E2E]::MapVirtualKey([uint32]$vk,0); [E2E]::keybd_event($vk,[byte]$sc,0,[UIntPtr]::Zero); Pump 45; [E2E]::keybd_event($vk,[byte]$sc,2,[UIntPtr]::Zero); Pump 85 }
foreach($c in 'nihao'.ToCharArray()){ Tap ([byte]$VK[[string]$c]) }
Pump 250
"PREEDIT=" + $tb.Text
$bmp = New-Object Drawing.Bitmap ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width), ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height)
$gfx = [Drawing.Graphics]::FromImage($bmp)
$gfx.CopyFromScreen(0,0,0,0,$bmp.Size)
$bmp.Save("C:\Users\SeanWang\AppData\Local\Temp\ime-e2e-candidates.png",[Drawing.Imaging.ImageFormat]::Png)
$gfx.Dispose(); $bmp.Dispose()
Tap ([byte]$VK.space)
Pump 900
"TEXT=" + $tb.Text
$form.Close()