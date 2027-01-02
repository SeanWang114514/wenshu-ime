$ErrorActionPreference='Stop'
$src = "C:\Users\SeanWang\AppData\Local\Temp\wenshu_verify"
New-Item -ItemType Directory -Force -Path $src | Out-Null
$exe = "D:\VibeCoding\wenshu-ime\VMenuSettingsRs\target\release\vmenu-settings.exe"
$p = Start-Process -FilePath $exe -ArgumentList @('--rime', $src, '--mutex', 'WenshuVerifyMutex1234') -PassThru
Start-Sleep -Seconds 3
Add-Type @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowProc cb, IntPtr l);
  public delegate bool EnumWindowProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumWindowProc cb, IntPtr l);
  [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public static List<IntPtr> OfPid(uint pid) {
    var list = new List<IntPtr>();
    EnumWindows((h,l) => { uint p; GetWindowThreadProcessId(h, out p); if (p==pid) list.Add(h); return true; }, IntPtr.Zero);
    return list;
  }
  public static List<string> Kids(IntPtr parent) {
    var list = new List<string>();
    EnumChildWindows(parent, (h,l) => { var sb = new StringBuilder(64); GetClassName(h, sb, 64); list.Add(sb.ToString()+" id="+GetDlgCtrlID(h)); return true; }, IntPtr.Zero);
    return list;
  }
}
"@
$tops = [W]::OfPid([uint32]$p.Id)
Write-Host ("toplevel windows: " + $tops.Count)
foreach ($t in $tops) {
  $sb = New-Object System.Text.StringBuilder 64
  [void][W]::GetClassName($t, $sb, 64)
  Write-Host ("WND " + $sb.ToString())
  [W]::Kids($t) | Where-Object { $_ -like 'Edit*' } | ForEach-Object { Write-Host ("  " + $_) }
}
Stop-Process -Id $p.Id -Force
Write-Host "killed"