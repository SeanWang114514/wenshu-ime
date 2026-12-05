$src = Join-Path $PSScriptRoot '..\bin\rime.dll'
if (-not (Test-Path $src)) { $src = 'D:\VibeCoding\wenshu-package\download\rime-userfreq.dll' }
$dst = 'C:\Program Files\Wenshu\rime.dll'
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',`"`$PSCommandPath`" -Verb RunAs
  exit
}
Stop-Process -Name WenshuServer -Force -ErrorAction SilentlyContinue
Copy-Item -LiteralPath $src -Destination $dst -Force
Start-Process 'C:\Program Files\Wenshu\WenshuServer.exe'
Write-Host ('UPDATED ' + (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash)
