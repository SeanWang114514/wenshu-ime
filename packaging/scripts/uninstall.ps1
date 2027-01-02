param([switch]$LibraryOnly)
$ErrorActionPreference = 'Stop'

# Windows PowerShell 在受限或异常 PSModulePath 下可能没有 Get-FileHash，这里自己算，保证自检可用。
function Get-WenshuFileHash([string]$path) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $stream = [IO.File]::OpenRead($path)
    try { ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '') } finally { $stream.Dispose() }
  } finally { $sha.Dispose() }
}

# Also used by install.ps1; importing functions never invokes the uninstaller.
# Fixed names only: the manifest supplies hashes, never paths to read or run.
function Get-WenshuToolHashes($dir) {
  $manifest = Join-Path $dir 'SHA256SUMS.txt'
  Assert-WenshuPath $manifest
  $expected = @{}
  foreach ($line in Get-Content -LiteralPath $manifest -Encoding UTF8 -ErrorAction Stop) {
    if (-not $line.Trim()) { continue }
    if ($line -notmatch '^([0-9a-f]{64})  (.+)$' -or $expected.ContainsKey($Matches[2])) { throw '工具校验清单格式错误或文件名重复。' }
    $expected[$Matches[2]] = $Matches[1]
  }
  foreach ($name in 'VMenuSettings.exe','wenshu-tray.exe','brand.ico','zh.ico','en.ico','caps.ico') {
    $path = Join-Path $dir $name
    Assert-WenshuPath $path
    $actual = if ([IO.File]::Exists($path) -and (Get-Item -LiteralPath $path).Length -gt 0) {
      (Get-WenshuFileHash $path)
    } else { 'MISSING' }
    [pscustomobject]@{ Name=$name; Expected=$expected[$name]; Actual=$actual; Ok=($expected[$name] -eq $actual) }
  }
}

function Get-WenshuStartup($dest, $userDir) {
  $settings = Join-Path $dest 'VMenuSettings.exe'
  return [ordered]@{
    WenshuServer = '"{0}"' -f (Join-Path $dest 'WenshuServer.exe')
    # VMenuSettingsRs already contains the native flag watcher and runs without a console.
    WenshuVMenuWatcher = '"{0}" --rime "{1}" --mutex WenshuVMenuSettingsGui' -f $settings,$userDir
    WenshuTrayIcon = '"{0}"' -f (Join-Path $dest 'wenshu-tray.exe')
  }
}

function Get-WenshuWatcherPath([string]$command) {
  # A mention of the filename in -Command, a shell history or another argument isn't a watcher.
  if ($command -match '^\s*(?:"(?:[^"]*\\)?(?:pwsh|powershell)\.exe"|(?:\S+\\)?(?:pwsh|powershell)(?:\.exe)?)\s+(?:(?:-NoProfile|-NonInteractive|-NoLogo|-ExecutionPolicy\s+\w+|-WindowStyle\s+\w+)\s+)*-File\s+(?:"([^"]+)"|(\S+))(?:\s|$)') {
    return ($Matches[1] + $Matches[2])
  }
}

function Test-WenshuProcess($proc, $dest) {
  if ($proc.Name -in @('powershell.exe','pwsh.exe')) {
    return (Get-WenshuWatcherPath $proc.CommandLine) -eq (Join-Path $dest 'vmenu-watcher-wenshu.ps1')
  }
  # 内置语音组件只匹配安装目录 voice\ 下的进程，独立安装的 SayIt.exe 不受影响。
  if ($proc.Name -in @('WenshuVoice.exe','sayit-llm.exe','context-probe.exe')) {
    return $proc.ExecutablePath -and $proc.ExecutablePath.StartsWith((Join-Path $dest 'voice') + '\', [StringComparison]::OrdinalIgnoreCase)
  }
  return ($proc.Name -in @('WenshuServer.exe','WenshuDeployer.exe','VMenuSettings.exe','VMenuSettings-Wenshu.exe','wenshu-tray.exe')) -and ($proc.ExecutablePath -eq (Join-Path $dest $proc.Name))
}

function Assert-WenshuVoiceIdle($dest, $processes) {
  foreach ($proc in $processes) {
    if ($proc.Name -in @('WenshuVoice.exe','sayit-llm.exe','context-probe.exe') -and (Test-WenshuProcess $proc $dest)) {
      throw '文枢语音仍在运行。请先保存会议/转写，停止录音并从文枢设置退出语音后台，再重试安装或卸载；未强制终止语音。'
    }
  }
}

function Assert-WenshuStandalone($dest, $runValues, $processes, [switch]$AllowUpgrade) {
  $userDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Wenshu'
  if ($runValues.WenshuVMenuWatcher -match '^"[^"]+" --rime "([^"]+)" --mutex WenshuVMenuSettingsGui$') { $userDir = $Matches[1] }
  $expected = Get-WenshuStartup $dest $userDir
  $conflicts = @()
  foreach ($name in $expected.Keys) {
    $command = $runValues.$name
    if ($null -eq $command) { continue }
    if ($command -ne $expected[$name]) { $conflicts += $name }
  }
  foreach ($name in 'WenshuStackWatchdog','WenshuIME') { if ($null -ne $runValues.$name) { $conflicts += $name } }
  foreach ($proc in $processes) {
    if (Test-WenshuProcess $proc $dest) { continue }
    if ($proc.Name -in @('powershell.exe','pwsh.exe')) {
      $scriptPath = Get-WenshuWatcherPath $proc.CommandLine
      if ($scriptPath -match '\\(?:vmenu-watcher-wenshu|ensure-wenshu-stack)\.ps1$') { $conflicts += $scriptPath }
    } elseif ($proc.Name -in @('WenshuServer.exe','WenshuDeployer.exe','VMenuSettings-Wenshu.exe','wenshu-tray.exe')) { $conflicts += $proc.Name }
  }
  if ($conflicts) {
    if (-not $AllowUpgrade) { throw ('检测到旧版或混合部署，未自动更改。请先备份配置、退出旧版并手动核对自启项：' + ($conflicts -join ', ')) }
    Write-Warning ('升级模式：将替换同产品旧版自启项/进程：' + ($conflicts -join ', '))
  }
}

function Get-WenshuContext([switch]$AllowUpgrade) {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($id)
  if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '请以管理员身份运行。' }
  if (-not [Environment]::Is64BitProcess) { throw '请使用 Windows x64 的 64 位 PowerShell 运行。' }
  $dest = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Wenshu'
  $userDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Wenshu'
  $imeKey = 'HKCU:\Software\Wenshu\IME'
  $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
  $ime = if (Test-Path -LiteralPath $imeKey) { Get-ItemProperty -LiteralPath $imeKey }
  if ($ime.RimeUserDir -and $ime.RimeUserDir.TrimEnd('\') -ne $userDir) { throw ('检测到自定义或旧版用户目录，请先备份并手动确认迁移，未自动更改：' + $ime.RimeUserDir) }
  $runValues = if (Test-Path -LiteralPath $runKey) { Get-ItemProperty -LiteralPath $runKey }
  $processes = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe' OR Name='WenshuServer.exe' OR Name='WenshuDeployer.exe' OR Name='VMenuSettings.exe' OR Name='VMenuSettings-Wenshu.exe' OR Name='wenshu-tray.exe' OR Name='WenshuVoice.exe' OR Name='sayit-llm.exe' OR Name='context-probe.exe'")
  Assert-WenshuVoiceIdle $dest $processes
  Assert-WenshuStandalone $dest $runValues $processes -AllowUpgrade:$AllowUpgrade
  if (-not $AllowUpgrade -and (Get-ScheduledTask | Where-Object { $_.TaskName -eq 'WenshuStackWatchdog' })) { throw '检测到 WenshuStackWatchdog 计划任务。请手动确认旧版部署，未自动更改。' }
  foreach ($dir in $dest,$userDir) { Assert-WenshuPath $dir }
  return @{ Dest=$dest; UserDir=$userDir; RunKey=$runKey; ImeKey=$imeKey; Ime=$ime; Processes=$processes; RunValues=$runValues }
}

function Assert-WenshuPath($path) {
  if ((Test-Path -LiteralPath $path) -and ((Get-Item -Force -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw ('拒绝写入或删除重定向路径：' + $path) }
}

function Stop-WenshuProcesses($context) {
  $voiceProcesses = @(Get-CimInstance Win32_Process -Filter "Name='WenshuVoice.exe' OR Name='sayit-llm.exe' OR Name='context-probe.exe'")
  Assert-WenshuVoiceIdle $context.Dest $voiceProcesses
  # Stop the watcher first so it cannot immediately restart settings during the upgrade.
  foreach ($proc in ($context.Processes | Sort-Object { $_.Name -notin @('powershell.exe','pwsh.exe') })) {
    if ($proc.Name -in @('WenshuVoice.exe','sayit-llm.exe','context-probe.exe')) { continue }
    if (-not (Test-WenshuProcess $proc $context.Dest)) { continue }
    $current = Get-Process -Id $proc.ProcessId -ErrorAction SilentlyContinue
    if ($current -and $current.Path -eq $proc.ExecutablePath -and [math]::Abs(($current.StartTime - $proc.CreationDate).Ticks) -lt 10) {
      Stop-Process -InputObject $current -Force
      if (-not $current.WaitForExit(5000)) { throw ('无法停止：' + $proc.Name) }
    }
  }
}

function Get-WenshuInstalledFiles($dest) {
  $manifest = Join-Path $dest 'wenshu-installed-files.txt'
  Assert-WenshuPath $dest
  Assert-WenshuPath $manifest
  $files = @(Get-Content -LiteralPath $manifest -Encoding UTF8)
  if (-not $files.Count) { throw '安装清单为空。' }
  foreach ($relative in $files) {
    if ($relative -match '[:/]|(^|\\)($|\\)|[. ](\\|$)' -or $relative -eq 'wenshu-installed-files.txt') { throw '安装清单路径无效。' }
    $path = $dest
    foreach ($part in $relative.Split('\')) { $path = Join-Path $path $part; Assert-WenshuPath $path }
  }
  return $files
}

function Remove-WenshuFiles($dest) {
  $manifest = Join-Path $dest 'wenshu-installed-files.txt'
  foreach ($relative in (Get-WenshuInstalledFiles $dest)) {
    $path = Join-Path $dest $relative
    if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
    $dir = Split-Path $path
    while ($dir -ne $dest -and (Test-Path -LiteralPath $dir -PathType Container) -and -not (Get-ChildItem -Force -LiteralPath $dir)) {
      [IO.Directory]::Delete($dir); $dir = Split-Path $dir
    }
  }
  Remove-Item -LiteralPath $manifest -Force
  if (-not (Get-ChildItem -LiteralPath $dest -Force)) { [IO.Directory]::Delete($dest) }
}

if ($LibraryOnly) { return }
$ctx = Get-WenshuContext
$dest = $ctx.Dest
$setup = Join-Path $dest 'WenshuSetup.exe'
if (-not (Test-Path -LiteralPath (Join-Path $dest 'wenshu-installed-files.txt') -PathType Leaf) -or -not (Test-Path -LiteralPath $setup -PathType Leaf)) { throw '未找到本版安装清单或注册工具，拒绝自动删除。' }
Assert-WenshuPath $setup
$null = Get-WenshuInstalledFiles $dest
Stop-WenshuProcesses $ctx
$u = Start-Process -FilePath $setup -ArgumentList '/u' -WorkingDirectory $dest -PassThru -Wait
if ($u.ExitCode -ne 0) { throw ('注销失败，保留程序文件，退出码 ' + $u.ExitCode) }
foreach ($name in (Get-WenshuStartup $dest $ctx.UserDir).Keys) {
  if ($null -ne $ctx.RunValues.$name) { Remove-ItemProperty -LiteralPath $ctx.RunKey -Name $name }
}
Remove-WenshuFiles $dest
Write-Host ('已卸载文枢输入法，保留用户配置与词典：' + $ctx.UserDir)
Write-Host '如需清除数据，请先另行备份，再手动删除上述用户目录。'
