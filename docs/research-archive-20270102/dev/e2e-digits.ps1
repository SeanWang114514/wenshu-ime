param([string]$Keys = "1,3", [string]$Out = "D:\VibeCoding\微信输入法逆向\dev\e2e-digits.png")
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class D2 {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr LoadKeyboardLayout(string id, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr ActivateKeyboardLayout(IntPtr hkl, uint flags);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern uint MapVirtualKey(uint code, uint map);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool alt);
}
"@
$VK = @{}
foreach ($c in "0123456789".ToCharArray()) { $VK[[string]$c] = 0x30 + [int][string]$c }
$VK["space"] = 0x20; $VK["enter"] = 0x0D; $VK["esc"] = 0x1B; $VK["back"] = 0x08
$hkl = [D2]::LoadKeyboardLayout("00000804", 1)
[D2]::ActivateKeyboardLayout($hkl, 0) | Out-Null
$form = New-Object System.Windows.Forms.Form
$form.Text = "Wenshu Digit E2E"
$form.StartPosition = "Manual"
$form.Location = New-Object System.Drawing.Point(60, 60)
$form.Width = 620; $form.Height = 260
$tb = New-Object System.Windows.Forms.TextBox
$tb.Dock = [System.Windows.Forms.DockStyle]::Fill
$tb.Multiline = $true
$tb.Font = New-Object System.Drawing.Font("Microsoft YaHei", 20)
$form.Controls.Add($tb)
$form.TopMost = $true
$form.Add_Shown({ $form.Activate(); $tb.Focus() })
$form.Show()
function Pump([int]$ms){ $end=[DateTime]::Now.AddMilliseconds($ms); while([DateTime]::Now -lt $end){ [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 10 } }
Pump 700
$tidMe=[D2]::GetWindowThreadProcessId($form.Handle,[ref]([uint32]0)); $pid2=0; $tidFg=[D2]::GetWindowThreadProcessId([D2]::GetForegroundWindow(),[ref]$pid2)
[D2]::AttachThreadInput($tidMe,$tidFg,$true) | Out-Null
[D2]::SwitchToThisWindow($form.Handle,$true)
[D2]::SetForegroundWindow($form.Handle) | Out-Null
[D2]::AttachThreadInput($tidMe,$tidFg,$false) | Out-Null
$tb.Focus(); Pump 400
function Tap([byte]$vk){ $sc=[D2]::MapVirtualKey([uint32]$vk,0); [D2]::keybd_event($vk,[byte]$sc,0,[UIntPtr]::Zero); Pump 45; [D2]::keybd_event($vk,[byte]$sc,2,[UIntPtr]::Zero); Pump 120 }
foreach ($k in $Keys.Split(",")) { $k=$k.Trim(); if ($k -ne "") { Tap ([byte]$VK[$k]) } }
Pump 400
"TEXT=[" + $tb.Text + "]"
$bmp = New-Object Drawing.Bitmap ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width), ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height)
$gfx = [Drawing.Graphics]::FromImage($bmp)
$gfx.CopyFromScreen(0,0,0,0,$bmp.Size)
$bmp.Save($Out,[Drawing.Imaging.ImageFormat]::Png)
$gfx.Dispose(); $bmp.Dispose()
"SHOT=" + $Out
$form.Close()
