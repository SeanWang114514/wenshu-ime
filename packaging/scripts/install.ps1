param([switch]$LibraryOnly, [switch]$Upgrade, [switch]$SkipSayIt, [switch]$SkipOrb, [switch]$NoLaunch)
$ErrorActionPreference = 'Stop'
$importOnly = $LibraryOnly

# verify-install.ps1 以 -LibraryOnly dot-source 本脚本，这里同时充当双方共用的钉住清单。
$neuralRuntime = @(
  @{ Root='user';   Name='lua\wenshu_neural.dll';                  Hash='9bd8fabe90e2f3992b2b6a82825df1ffb40e2d0370a0aa5a9a4dd1f92e480959' },
  @{ Root='shared'; Name='neural\sentence-model.safetensors';      Hash='6582643f0aa6f28d07717d752b20adf09f92ae240c6813bc48e35c016df64dfe' },
  @{ Root='shared'; Name='neural\sentence-model-desktop.safetensors';Hash='94f76e88f8a3fca46c8b1e704f189ce32fedd24d1ea281508733ee3cab986b84' },
  @{ Root='shared'; Name='neural\MSIME-WINDOWS-LICENSE.txt';       Hash='8b1ba204bb69a0ade2bfcf65ef294a920f6bb361b317dba43c7ef29d96332b9b' }
)
$modelRuntime = @(
  @{ Name='nova_lm\gpt2.gguf';       Hash='b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3' },
  @{ Name='nova_lm\charmap.tsv';     Hash='dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6' },
  @{ Name='nova_lm\nova_rare.txt';   Hash='2e3d327e3a1eb40262af21fe66aaa6f0875b0ddc403ba7f5f1337d346730feb1' },
  @{ Name='nova_lm\nova_lexicon.txt';Hash='48d8ed88386b7eb74cf2688a4a75ffbdd5ab0ab9b8478a9231e9ab19ec9200f7' }
)
$luaRuntime = @(
  @{ Name='lua\composition_context.lua'; Hash='a13cfb36d79797d9a3e2b01a10a9471eae2472c0973492921e2e40923de182cb' },
  @{ Name='lua\nova_bridge.lua';         Hash='1b3b14d78b0699b1c370c2cf8e121eb84afae6d8d1a3a9e241d7668e6dc5ebc3' },
  @{ Name='lua\nova_context.lua';        Hash='8857dab0dc35f658a0ead46c537fea0d6943ac12cdd24956f78c645b29de7804' },
  @{ Name='lua\prediction_filter.lua';   Hash='d962d440b2874cf8640e7ccbf589ca561c364922e637b58bec3a9a4286370b60' },
  @{ Name='lua\prediction_capture.lua';  Hash='5fef32a77f37ae0386931fc6127ad3f93761b88fe2d220cdd59b8851fa3494a3' }
)
$rimeHash = '66cf04ddb38dd854e13e631f1f1b19b295e7e160e43c469d251e9890f2977c21'
. (Join-Path $PSScriptRoot 'uninstall.ps1') -LibraryOnly

# 已被 TSF 宿主加载的 wenshux64.dll 无法直接覆盖：先改名让位，再写入新文件。
function Copy-WenshuLocked($src, $dst) {
  try { [IO.File]::Copy($src, $dst, $true); return }
  catch [IO.IOException] { }
  catch [UnauthorizedAccessException] { }
  $aside = $dst + '.replaced-' + (Get-Date -Format 'yyyyMMddHHmmss')
  if ([IO.File]::Exists($dst)) { [IO.File]::Move($dst, $aside) }
  [IO.File]::Copy($src, $dst, $true)
}

# Copy files by relative path: Copy-Item -Recurse nests lua\lua on the second install.
function Copy-WenshuTree($from, $to, [switch]$Profile, $defaults, [string]$relative = '') {
  Assert-WenshuPath $from
  Assert-WenshuPath $to
  [void][IO.Directory]::CreateDirectory($to)
  foreach ($item in Get-ChildItem -LiteralPath $from -Force) {
    $name = $relative + $item.Name
    $target = Join-Path $to $item.Name
    Assert-WenshuPath $target
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw ('安装包包含重定向路径：' + $item.FullName) }
    if ($Profile -and $name -match '(^|\\)(build|sync|backup|.*[.]userdb(?:-wal|-shm)?|installation[.]yaml|user[.]yaml|user_freq[.]txt|clipboard-cache[.]txt)$') { continue }
    if ($item.PSIsContainer) {
      Copy-WenshuTree $item.FullName $target -Profile:$Profile -defaults $defaults -relative ($name + '\')
      continue
    }
    if ($Profile -and [IO.File]::Exists($target)) {
      # Only update runtime code and stock assets. Dictionaries, settings, learned data,
      # custom phrases and the writable cold_word_drop tables belong to the user.
      $replace = $name -match '^lua\\(?:.*[.]lua|wenshu_neural[.]dll)$|^[^\\]+[.]schema[.]yaml$|^(?:default|weasel|symbols_v|symbols_caps_v)[.]yaml$|^(?:zh|en|caps)[.]ico$|^nova_lm\\(?:gpt2[.]gguf|charmap[.]tsv|nova_rare[.]txt|nova_lexicon[.]txt)$|^neural\\(?:sentence-model(?:-desktop)?[.]safetensors|MSIME-WINDOWS-LICENSE[.]txt)$'
      if ($name -match '^lua\\cold_word_drop\\(?:hide|drop|reduce_freq)_words[.]lua$') { continue }
      # 许可证是产品资产，但用户目录里已有的同名文件不覆盖。
      if ($name -eq 'neural\MSIME-WINDOWS-LICENSE.txt' -and [IO.File]::Exists($target)) { continue }
      if ($name -like '*.custom.yaml' -and $defaults -and $name -notmatch '\\') {
        # Never reserialize hand-edited YAML or re-enable filters a user disabled.
        $previous = Join-Path $defaults $name
        Assert-WenshuPath $previous
        $hash = Get-WenshuFileHash $target
        if ([IO.File]::Exists($previous)) {
          $replace = $hash -eq (Get-WenshuFileHash $previous)
        } elseif ($name -eq 'rime_ice.custom.yaml') {
          # Last standalone 1.0.16 package, before defaults were tracked.
          $replace = $hash -eq 'F3BA730B64727BFD983CCC2506F33850B7B7A70EABAF435BE702746514247A2A'
        }
        if (-not $replace) { Write-Host ('保留自定义配置，新版默认值可在 defaults 中对照：' + $name) }
      }
      if (-not $replace) { continue }
      # A failed copy must not truncate a working model, schema or user profile.
      $tmp = Join-Path $to ([IO.Path]::GetRandomFileName())
      [IO.File]::Copy($item.FullName, $tmp)
      try { [IO.File]::Replace($tmp, $target, [NullString]::Value) }
      catch [IO.IOException] { Copy-WenshuLocked $tmp $target; Remove-Item -LiteralPath $tmp -Force }
    } else {
      Copy-WenshuLocked $item.FullName $target
    }
    if (-not $Profile) { $target }
  }
}

function Merge-WenshuProfile($from, $to, $defaults) {
  if ($defaults) { Assert-WenshuPath $defaults }
  Copy-WenshuTree $from $to -Profile -defaults $defaults
}

function Assert-WenshuPackage($root) {
  $required = @('bin\WenshuSetup.exe','bin\WenshuServer.exe','bin\WenshuDeployer.exe','bin\rime.dll',
    'bin\wenshu.dll','bin\wenshux64.dll','shared\weasel.yaml','user\rime_ice.custom.yaml',
    'shared\preview\color_scheme_wenshu_ink.png','shared\preview\color_scheme_wenshu_ink_dark.png',
    'user\rime_ice.schema.yaml','user\lua\menu_filter.lua',
    'shared\nova_lm\gpt2.gguf','shared\nova_lm\charmap.tsv','shared\nova_lm\nova_rare.txt',
    'shared\nova_lm\nova_lexicon.txt','shared\neural\sentence-model.safetensors',
    'shared\neural\sentence-model-desktop.safetensors','shared\neural\MSIME-WINDOWS-LICENSE.txt',
    'user\lua\composition_context.lua','user\lua\nova_bridge.lua','user\lua\nova_context.lua',
    'user\lua\prediction_filter.lua','user\lua\wenshu_neural.dll',
    'tools\VMenuSettings.exe','tools\wenshu-tray.exe','tools\brand.ico','tools\zh.ico','tools\en.ico','tools\caps.ico',
    'voice\WenshuVoice.exe','voice\context-probe.exe','voice\sayit-llm.exe',
    'voice\resources\ocr\PP-OCRv6_tiny_det.mnn','voice\resources\licenses\GPL-3.0.txt',
    'verify-install.ps1','verify-install.bat','uninstall.ps1')
  foreach ($name in $required) {
    $path = Join-Path $root $name
    if (-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw ('安装包缺少有效文件：' + $name) }
  }
  foreach ($a in $neuralRuntime) {
    $path = Join-Path (Join-Path $root $a.Root) $a.Name
    if (-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw ('安装包缺少神经预测运行时：' + $a.Name) }
    if ((Get-WenshuFileHash $path).ToLowerInvariant() -ne $a.Hash) { throw ('神经预测运行时 SHA-256 校验失败：' + $a.Name) }
  }
  foreach ($a in $modelRuntime) {
    $path = Join-Path (Join-Path $root 'shared') $a.Name
    if (-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw ('安装包缺少语言模型运行时：' + $a.Name) }
    if ((Get-WenshuFileHash $path).ToLowerInvariant() -ne $a.Hash) { throw ('语言模型运行时 SHA-256 校验失败：' + $a.Name) }
  }
  foreach ($a in $luaRuntime) {
    $path = Join-Path (Join-Path $root 'user') $a.Name
    if (-not [IO.File]::Exists($path) -or (Get-Item -LiteralPath $path).Length -eq 0) { throw ('安装包缺少预测 Lua 模块：' + $a.Name) }
    if ((Get-WenshuFileHash $path).ToLowerInvariant() -ne $a.Hash) { throw ('预测 Lua 模块 SHA-256 校验失败：' + $a.Name) }
  }
  $rimePath = Join-Path $root 'bin\rime.dll'
  if ((Get-WenshuFileHash $rimePath).ToLowerInvariant() -ne $rimeHash) { throw '安装包 rime.dll SHA-256 校验失败。' }
  foreach ($tool in Get-WenshuToolHashes (Join-Path $root 'tools')) {
    if (-not $tool.Ok) { throw ('文枢工具 SHA-256 校验失败：' + $tool.Name) }
  }
  # 内置文枢语音整树按随包 SHA256SUMS.txt 逐项校验，缺项/改包都在安装前拒绝。
  $voiceRoot = Join-Path $root 'voice'
  $voiceManifest = Join-Path $voiceRoot 'SHA256SUMS.txt'
  if (-not [IO.File]::Exists($voiceManifest)) { throw '内置文枢语音缺少 SHA256SUMS.txt，拒绝安装。' }
  $voiceEntries = 0
  foreach ($line in Get-Content -LiteralPath $voiceManifest -Encoding UTF8) {
    if (-not $line.Trim()) { continue }
    if ($line -notmatch '^([0-9a-fA-F]{64})  (.+)$') { throw '内置文枢语音 SHA256SUMS.txt 格式错误。' }
    $expected = $Matches[1].ToLowerInvariant(); $relative = $Matches[2]
    if ($relative -match '(^|\\)\.\.(\\|$)' -or $relative -match '^[\\/]|[:]') { throw ('内置文枢语音清单路径非法：' + $relative) }
    $path = Join-Path $voiceRoot $relative
    if (-not [IO.File]::Exists($path)) { throw ('内置文枢语音文件缺失：' + $relative) }
    if ((Get-WenshuFileHash $path).ToLowerInvariant() -ne $expected) { throw ('内置文枢语音 SHA-256 校验失败：' + $relative) }
    $voiceEntries++
  }
  if ($voiceEntries -lt 30) { throw ('内置文枢语音清单条目异常：' + $voiceEntries) }
  foreach ($staleName in @('SayIt_2.2.7_x64-setup.exe','SayIt_2.3.0_x64-setup.exe')) {
    if (@(Get-ChildItem -LiteralPath $root -Recurse -File -Filter $staleName -ErrorAction SilentlyContinue).Count -gt 0) { throw ('安装包仍包含外部 SayIt 安装器：' + $staleName) }
  }
}

function Install-WenshuFiles($root, $programDir, $profileDir) {
  $manifest = Join-Path $programDir 'wenshu-installed-files.txt'
  Assert-WenshuPath $manifest
  $previousFiles = if ([IO.File]::Exists($manifest)) { Get-WenshuInstalledFiles $programDir }
  $defaults = Join-Path $programDir 'defaults'
  $seed = Join-Path $root 'user'
  $previewSource = Join-Path $root 'shared\preview'
  $previewTarget = Join-Path $programDir 'data\preview'
  $previewNames = @(Get-ChildItem -LiteralPath $previewSource -Filter 'color_scheme_wenshu_*.png' -File | ForEach-Object { $_.Name })
  if ($previewNames.Count -ne 2) { throw ('安装包需要且只需要两张文枢自有配色预览图；实际：' + $previewNames.Count) }
  if ([IO.Directory]::Exists($previewTarget)) {
    Assert-WenshuPath $previewTarget
    foreach ($oldPreview in Get-ChildItem -LiteralPath $previewTarget -Filter 'color_scheme_*.png' -File) {
      if ($oldPreview.Name -notin $previewNames) {
        Assert-WenshuPath $oldPreview.FullName
        Remove-Item -LiteralPath $oldPreview.FullName -Force
      }
    }
  }
  $installed = @(
    Copy-WenshuTree (Join-Path $root 'bin') $programDir
    Copy-WenshuTree (Join-Path $root 'shared') (Join-Path $programDir 'data')
    Copy-WenshuTree (Join-Path $root 'tools') $programDir
    Copy-WenshuTree (Join-Path $root 'voice') (Join-Path $programDir 'voice')
    foreach ($name in 'verify-install.ps1','verify-install.bat','uninstall.ps1','install.ps1') {
      $target = Join-Path $programDir $name
      Assert-WenshuPath $target
      [IO.File]::Copy((Join-Path $root $name), $target, $true)
      $target
    }
    foreach ($name in 'build-info.json') {
      $target = Join-Path $programDir $name
      Assert-WenshuPath $target
      [IO.File]::Copy((Join-Path $root $name), $target, $true)
      $target
    }
    Merge-WenshuProfile $seed $profileDir $defaults
    [void][IO.Directory]::CreateDirectory($defaults)
    foreach ($file in Get-ChildItem -LiteralPath $seed -Filter '*.custom.yaml' -File) {
      $target = Join-Path $defaults $file.Name
      Assert-WenshuPath $target
      [IO.File]::Copy($file.FullName, $target, $true)
      $target
    }
  )
  $files = @($installed | ForEach-Object { $_.Substring($programDir.Length + 1) })
  if ($previousFiles) { $files += @($previousFiles) }
  $files | Sort-Object -Unique | Set-Content -LiteralPath $manifest -Encoding UTF8
}

function Invoke-Native {
  param([string]$Exe, [string]$Arguments, [int]$TimeoutSec = 300)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Exe
  $psi.Arguments = $Arguments
  $psi.WorkingDirectory = Split-Path $Exe
  $psi.UseShellExecute = $false
  $proc = [System.Diagnostics.Process]::Start($psi)
  if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
    try { $proc.Kill() } catch {}
    throw "超时: $Exe $Arguments"
  }
  return $proc.ExitCode
}

if ($importOnly) { return }
Assert-WenshuPackage $PSScriptRoot
$ctx = Get-WenshuContext -AllowUpgrade:$Upgrade
$dest = $ctx.Dest
$userDir = $ctx.UserDir
Write-Host "正在安装文枢输入法：$dest；用户数据：$userDir"
if ($Upgrade) {
  # 同产品旧版（早期开发目录部署）残留：进程、计划任务、被替换的宿主文件名。
  Write-Host '升级：清理旧版开发目录自启项…'
  foreach ($n in 'VMenuSettings','VMenuSettings-Wenshu','wenshu-tray','WenshuServer','VMenu') {
    Get-Process -Name $n -ErrorAction SilentlyContinue | ForEach-Object { try { $_.Kill(); $_.WaitForExit(5000) | Out-Null } catch { } }
  }
  # 开发期的 VMenu.exe watch 会不停拉起旧的 VMenuSettings，必须先掐掉。
  Get-CimInstance Win32_Process -Filter "Name='VMenu.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '\swatch(\s|$)' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '(vmenu-watcher-wenshu|ensure-wenshu-stack)\.ps1' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -eq 'WenshuStackWatchdog' } | ForEach-Object { Unregister-ScheduledTask -TaskName $_.TaskName -Confirm:$false }
  Remove-Item -LiteralPath (Join-Path $dest 'VMenuSettings-Wenshu.exe') -Force -ErrorAction SilentlyContinue
  Get-ChildItem -LiteralPath $dest -Recurse -File -Filter '*.replaced-*' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  # 旧语音方案（Python/VoiceOverlay/llama.cpp）已整体下线，升级时清掉程序目录里的残骸。
  foreach ($old in 'VoiceOverlay.exe','VoiceInput.exe','voice-overlay.exe','voice-input.exe','llama-server.exe','vmenu-watcher-wenshu.ps1','下载Qwen模型.bat','语音输入设置.bat','语音输入.bat') {
    Remove-Item -LiteralPath (Join-Path $dest $old) -Force -ErrorAction SilentlyContinue
  }
  Get-ChildItem -LiteralPath $dest -File -Filter 'voice-*.py' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  # 旧外部 SayIt 桥接目录与旧版语音目录在升级时整体替换；只动程序目录，不触碰用户独立安装的 SayIt。
  Assert-WenshuVoiceIdle $dest @(Get-CimInstance Win32_Process -Filter "Name='WenshuVoice.exe' OR Name='sayit-llm.exe' OR Name='context-probe.exe'")
  foreach ($oldDir in 'llama.cpp','voice','sayit') { $p = Join-Path $dest $oldDir; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue } }
  Start-Sleep -Milliseconds 800
}
Stop-WenshuProcesses $ctx
Install-WenshuFiles $PSScriptRoot $dest $userDir

# 托盘图标属于产品资产：用户目录里的旧图标不能顶掉文枢品牌。
foreach ($iconName in 'brand.ico','zh.ico','en.ico','caps.ico') {
  $iconSrc = Join-Path $dest $iconName
  $iconDst = Join-Path $userDir $iconName
  if ((Test-Path -LiteralPath $iconSrc) -and (-not (Test-Path -LiteralPath $iconDst) -or (Get-WenshuFileHash $iconSrc) -ne (Get-WenshuFileHash $iconDst))) {
    Copy-Item -LiteralPath $iconSrc -Destination $iconDst -Force
  }
}

$hant = if ($null -ne $ctx.Ime.Hant) { $ctx.Ime.Hant } else { 0 }
function Set-WenshuProfilePath {
  if (-not (Test-Path -LiteralPath $ctx.ImeKey)) { New-Item -Path $ctx.ImeKey -Force | Out-Null }
  New-ItemProperty -Path $ctx.ImeKey -Name 'RimeUserDir' -Value $userDir -PropertyType String -Force | Out-Null
  New-ItemProperty -Path $ctx.ImeKey -Name 'Hant' -Value $hant -PropertyType DWord -Force | Out-Null
}
Set-WenshuProfilePath
Write-Host '注册文枢输入法…'
$code = Invoke-Native (Join-Path $dest 'WenshuSetup.exe') '/s'
if ($code -ne 0) { throw "文枢输入法注册失败，退出码 $code" }
# Setup may write its own defaults. Restore the user's directory and Simplified/Traditional choice.
Set-WenshuProfilePath

Write-Host '部署文枢配置和整句模型…'
$failMarker = Join-Path $userDir 'deploy-failed.txt'
Assert-WenshuPath $failMarker
try {
  $code = Invoke-Native (Join-Path $dest 'WenshuDeployer.exe') '/deploy'
  if ($code -ne 0) { throw "文枢输入法部署失败，退出码 $code。请重新部署后重试安装。" }
} catch {
  (Get-Date -Format o) + ' ' + $_.Exception.Message | Set-Content -LiteralPath $failMarker -Encoding UTF8
  throw
}
if (Test-Path -LiteralPath $failMarker) { Remove-Item -LiteralPath $failMarker -Force }

# 文枢语音已内置为 voice\WenshuVoice.exe（SayIt 源码集成构建）；不再执行任何外部 SayIt 安装器。
# -SkipSayIt / -SkipOrb 仅保留为旧调用方兼容参数，内置语音不再需要单独安装或写注册表开关。
$voiceExe = Join-Path $dest 'voice\WenshuVoice.exe'
if (-not (Test-Path -LiteralPath $voiceExe)) { throw '内置文枢语音可执行文件缺失，安装中止。' }
Write-Host '文枢语音已随包内置（无需安装外部 SayIt）。'
if (-not $SkipOrb) {
  # 首次配置由内置语音在用户主动打开时完成，安装阶段不启动、不录音、不加载模型。
  Write-Host '首次打开「文枢语音」后可在其中启用悬浮球与全屏手势白名单。'
}
$startup = Get-WenshuStartup $dest $userDir
if (-not (Test-Path -LiteralPath $ctx.RunKey)) { New-Item -Path $ctx.RunKey -Force | Out-Null }
foreach ($entry in $startup.GetEnumerator()) {
  New-ItemProperty -Path $ctx.RunKey -Name $entry.Key -Value $entry.Value -PropertyType String -Force | Out-Null
}
# 同产品遗留的自启项（旧开发目录看门狗等）会把旧版进程拉起来，装机即清掉。
foreach ($legacy in @('WenshuIME','WenshuServer','WenshuVMenuWatcher','WenshuVoiceOverlay','WenshuTrayIcon','WenshuStackWatchdog','wenshu-tray.exe')) {
  if (-not $startup.Contains($legacy)) { Remove-ItemProperty -Path $ctx.RunKey -Name $legacy -ErrorAction SilentlyContinue }
}
if ($NoLaunch) {
  Write-Host '自启项已写入；-NoLaunch 跳过立即启动。'
} else {
  foreach ($entry in $startup.GetEnumerator()) {
    if ($entry.Key -eq 'WenshuVMenuWatcher') {
      Start-Process -FilePath (Join-Path $dest 'VMenuSettings.exe') -ArgumentList ('--rime "' + $userDir + '" --mutex WenshuVMenuSettingsGui') -WorkingDirectory $dest -WindowStyle Hidden
    } else {
      Start-Process -FilePath $entry.Value.Trim('"') -WorkingDirectory $dest
    }
  }
}
Write-Host '文枢输入法安装完成。可从托盘打开文枢设置；如需添加键盘，请在 Windows 语言设置中选择「文枢」。'
