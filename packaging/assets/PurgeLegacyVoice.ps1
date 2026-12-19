param([string]$ProgramDir = 'C:\Program Files\Wenshu')
$log = Join-Path $env:TEMP 'wenshu-purge.log'
'start ' + (Get-Date -Format s) | Set-Content -LiteralPath $log -Encoding utf8
$names = 'VoiceOverlay.exe','VoiceInput.exe','voice-overlay.exe','voice-input.exe','llama-server.exe','下载Qwen模型.bat','语音输入设置.bat','语音输入.bat'
# 旧语音的程序映像可能仍被一个已启动的进程映射，此时删除会被拒绝；
# 这种情况登记到 PendingFileRenameOperations，由下次开机完成删除。
function Schedule-DeleteOnReboot([string]$p) {
  $key = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
  $cur = @(Get-ItemProperty -Path $key -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
  $entry = '\??\' + $p
  if ($cur -contains $entry) { return }
  Set-ItemProperty -Path $key -Name PendingFileRenameOperations -Value ([string[]]($cur + $entry + '')) -Type MultiString
}
function Remove-Legacy([string]$p) {
  if (-not (Test-Path -LiteralPath $p)) { return }
  try { Remove-Item -LiteralPath $p -Force -ErrorAction Stop; ("removed " + $p) | Add-Content -LiteralPath $log -Encoding utf8; return } catch { }
  try { & takeown.exe /f $p /a 2>&1 | Out-Null; & icacls.exe $p /grant '*S-1-5-32-544:(F)' 2>&1 | Out-Null; Remove-Item -LiteralPath $p -Force -ErrorAction Stop; ("removed-after-takeown " + $p) | Add-Content -LiteralPath $log -Encoding utf8; return } catch { }
  try { Schedule-DeleteOnReboot $p; ("scheduled-on-reboot " + $p) | Add-Content -LiteralPath $log -Encoding utf8 }
  catch { ("failed " + $p + ' : ' + $_.Exception.Message) | Add-Content -LiteralPath $log -Encoding utf8 }
}
foreach ($n in $names) { Remove-Legacy (Join-Path $ProgramDir $n) }
foreach ($d in 'llama.cpp','voice') { $p = Join-Path $ProgramDir $d; if (Test-Path -LiteralPath $p) { try { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop; ("removed " + $p) | Add-Content -LiteralPath $log -Encoding utf8 } catch { ("failed " + $p + ' : ' + $_.Exception.Message) | Add-Content -LiteralPath $log -Encoding utf8 } } }
'done' | Add-Content -LiteralPath $log -Encoding utf8