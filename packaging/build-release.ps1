# build-release.ps1 — build the complete Wenshu runtime payload, then wrap it with the SayIt wizard.
param(
  [string]$Version = '1.1.11',
  [switch]$SkipZip,
  [switch]$SkipExe,
  [switch]$KeepStage,
  [string]$PackageRoot,
  [string]$NativeRuntime,
  [string]$VoicePayload,
  [string]$TrayExe,
  [string]$DataRoot
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $NativeRuntime) { $NativeRuntime = Join-Path $PSScriptRoot 'assets\native-runtime' }
if (-not $VoicePayload) { $VoicePayload = Join-Path (Split-Path $Root -Parent) 'say-it-fullscreen\src-tauri\target\wenshu-voice-payload' }
if (-not $TrayExe) { $TrayExe = 'D:\VibeCoding\wenshu-fix-20270102\dev\tray-brand\target\x86_64-pc-windows-gnu\release\wenshu-brand-tray.exe' }
$VoicePayload = (Resolve-Path -LiteralPath $VoicePayload).Path
$TrayExe = (Resolve-Path -LiteralPath $TrayExe).Path
$toolInputs = @(
  @{ Path=(Join-Path $Root 'VMenuSettingsRs\target\x86_64-pc-windows-gnu\release\vmenu-settings.exe'); Hash='a1eb10dbaa4e53194aa0fb2d7013e472e7e1fa206c9ed6c81fd4518c7599b2bb' },
  @{ Path=$TrayExe; Hash='708055d70d55f212abc2b0cd1c819031c131dba573b86503c44fb15b46ac4f1a' }
)
foreach ($tool in $toolInputs) {
  if ((Get-FileHash -LiteralPath $tool.Path -Algorithm SHA256).Hash.ToLowerInvariant() -ne $tool.Hash) {
    throw ('First-party tool input mismatch: ' + $tool.Path)
  }
}
$nativeLock = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'native-runtime.lock.json') -Raw | ConvertFrom-Json
foreach ($entry in $nativeLock.files) {
  $inputFile = Get-Item -LiteralPath (Join-Path $NativeRuntime $entry.name)
  if ($inputFile.Length -ne $entry.size -or (Get-FileHash -LiteralPath $inputFile.FullName).Hash.ToLowerInvariant() -ne $entry.sha256) {
    throw ('Native runtime input mismatch: ' + $entry.name)
  }
}
if (-not $DataRoot) { $DataRoot = 'D:\VibeCoding\wenshu-voice-build-data' }
if (-not $PackageRoot) { $PackageRoot = Join-Path (Split-Path $Root -Parent) 'wenshu-package' }
$PackageRoot = (Resolve-Path -LiteralPath $PackageRoot).Path
$FullBuilder = Join-Path $PackageRoot 'build-package.ps1'
$BuildRoot = Join-Path $Root 'out-full'
$FullOut = Join-Path $BuildRoot ('build-' + $Version)
$Stage = Join-Path $Root ('stage\WenshuIME-' + $Version)
$Out = Join-Path $Root 'out'
$ProfileRoot = Join-Path $Root 'rime-sandbox'
$DataRoot = (Resolve-Path -LiteralPath $DataRoot).Path
if (-not (Test-Path $FullBuilder)) { throw "完整打包器不存在: $FullBuilder" }
if (-not (Test-Path $ProfileRoot)) { throw "文枢配置目录不存在: $ProfileRoot" }
if (-not (Test-Path $DataRoot)) { throw "发布数据目录不存在: $DataRoot" }
if (-not ($Version -match '^\d+\.\d+\.\d+$')) { throw "版本号格式非法: $Version" }

function Assert-ChildPath([string]$Path, [string]$Parent, [string]$Label) {
  $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
  $base = [IO.Path]::GetFullPath($Parent).TrimEnd('\') + '\'
  if (-not $full.StartsWith($base, [StringComparison]::OrdinalIgnoreCase)) {
    throw ($Label + ' 路径越界: ' + $full)
  }
}
Assert-ChildPath $FullOut $BuildRoot 'FullOut'
Assert-ChildPath $Stage (Join-Path $Root 'stage') 'Stage'
if (Test-Path -LiteralPath $FullOut) { Remove-Item -LiteralPath $FullOut -Recurse -Force }
if (Test-Path -LiteralPath $Stage) { Remove-Item -LiteralPath $Stage -Recurse -Force }
New-Item -ItemType Directory -Path $FullOut -Force | Out-Null

$builderArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$FullBuilder,'-Version',$Version,'-OutDir',$FullOut,'-PkgRoot',$PackageRoot,'-RepoRoot',$Root,'-ProfileRoot',$ProfileRoot,'-DataRoot',$DataRoot,'-TrayExe',$TrayExe,'-SkipZip','-SkipSyncCheck','-AllowUnpinnedTool')
& powershell.exe @builderArgs
if ($LASTEXITCODE -ne 0) { throw "完整文枢打包失败: $LASTEXITCODE" }
$sourceStage = Join-Path $FullOut ('WenshuIME-' + $Version)
if (-not (Test-Path $sourceStage)) { throw "完整包 stage 未生成: $sourceStage" }
New-Item -ItemType Directory -Path $Stage -Force | Out-Null
Get-ChildItem -LiteralPath $sourceStage -Force | Copy-Item -Destination $Stage -Recurse -Force
foreach ($entry in $nativeLock.files) {
  Copy-Item -LiteralPath (Join-Path $NativeRuntime $entry.name) -Destination (Join-Path $Stage ('bin\' + $entry.name)) -Force
}

# 大模型放入只读共享数据目录，避免 Windows 中文用户目录下 C++ ifstream 打开失败。
$modelLayout = @(
  @{ Area='nova_lm'; Files=@('gpt2.gguf','charmap.tsv','nova_rare.txt','nova_lexicon.txt') },
  @{ Area='neural';  Files=@('sentence-model.safetensors','sentence-model-desktop.safetensors','MSIME-WINDOWS-LICENSE.txt') }
)
foreach ($group in $modelLayout) {
  $dstDir = Join-Path $Stage ('shared\' + $group.Area)
  New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
  foreach ($name in $group.Files) {
    $src = Join-Path $Stage ('user\' + $group.Area + '\' + $name)
    $dst = Join-Path $dstDir $name
    if (Test-Path -LiteralPath $src) {
      Move-Item -LiteralPath $src -Destination $dst -Force
    } elseif (-not (Test-Path -LiteralPath $dst)) {
      throw ('发布载荷缺少模型文件: ' + $group.Area + '\' + $name)
    }
  }
  $srcDir = Join-Path $Stage ('user\' + $group.Area)
  if ((Test-Path -LiteralPath $srcDir) -and -not (Get-ChildItem -LiteralPath $srcDir -Force)) {
    Remove-Item -LiteralPath $srcDir -Force
  }
}

# 安装/卸载/自检脚本以仓库为准，确保源码与发布载荷一致。
$localScripts = Join-Path $PSScriptRoot 'scripts'
$scriptNames = @('install.ps1','uninstall.ps1','verify-install.ps1','README.txt',
  'verify-install.bat','安装文枢输入法.bat')
foreach ($name in $scriptNames) {
  $src = Join-Path $localScripts $name
  if (-not (Test-Path -LiteralPath $src)) { throw ('仓库安装脚本缺失: ' + $src) }
  Copy-Item -LiteralPath $src -Destination (Join-Path $Stage $name) -Force
}
foreach ($name in @('install.ps1','uninstall.ps1','verify-install.ps1')) {
  $scriptPath = Join-Path $Stage $name
  $bytes = [IO.File]::ReadAllBytes($scriptPath)
  if ($bytes.Length -lt 3 -or $bytes[0] -ne 239 -or $bytes[1] -ne 187 -or $bytes[2] -ne 191) {
    throw ('Windows PowerShell 安装脚本必须为 UTF-8 BOM: ' + $name)
  }
  $quoted = $scriptPath.Replace("'","''")
  $probe = "`$t=`$null;`$e=`$null;[void][Management.Automation.Language.Parser]::ParseFile('$quoted',[ref]`$t,[ref]`$e);if(`$e.Count){`$e|Out-String|Write-Error;exit 1}"
  & powershell.exe -NoProfile -NonInteractive -Command $probe
  if ($LASTEXITCODE -ne 0) { throw ('Windows PowerShell 5.1 语法检查失败: ' + $name) }
}

# 跨机关键资产必须存在且摘要固定；发行包不包含用户学习数据。
$critical = @(
  @{ Rel='bin\rime.dll'; Hash='66cf04ddb38dd854e13e631f1f1b19b295e7e160e43c469d251e9890f2977c21' },
  @{ Rel='shared\nova_lm\gpt2.gguf'; Hash='b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3' },
  @{ Rel='shared\nova_lm\charmap.tsv'; Hash='dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6' },
  @{ Rel='shared\neural\sentence-model.safetensors'; Hash='6582643f0aa6f28d07717d752b20adf09f92ae240c6813bc48e35c016df64dfe' },
  @{ Rel='shared\neural\sentence-model-desktop.safetensors'; Hash='94f76e88f8a3fca46c8b1e704f189ce32fedd24d1ea281508733ee3cab986b84' },
  @{ Rel='user\lua\composition_context.lua'; Hash='a13cfb36d79797d9a3e2b01a10a9471eae2472c0973492921e2e40923de182cb' },
  @{ Rel='user\lua\nova_bridge.lua'; Hash='1b3b14d78b0699b1c370c2cf8e121eb84afae6d8d1a3a9e241d7668e6dc5ebc3' },
  @{ Rel='user\lua\nova_context.lua'; Hash='8857dab0dc35f658a0ead46c537fea0d6943ac12cdd24956f78c645b29de7804' },
  @{ Rel='user\lua\prediction_filter.lua'; Hash='d962d440b2874cf8640e7ccbf589ca561c364922e637b58bec3a9a4286370b60' },
  @{ Rel='user\lua\prediction_capture.lua'; Hash='5fef32a77f37ae0386931fc6127ad3f93761b88fe2d220cdd59b8851fa3494a3' }
)
foreach ($entry in $critical) {
  $p = Join-Path $Stage $entry.Rel
  if (-not (Test-Path -LiteralPath $p)) { throw ('发布载荷缺少关键文件: ' + $entry.Rel) }
  if ($entry.Hash -and (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() -ne $entry.Hash) {
    throw ('发布载荷关键文件摘要不匹配: ' + $entry.Rel)
  }
}

# 旧的外部 SayIt 安装器/桥接脚本不得进入新载荷；升级时由 install.ps1 清理。
$legacySayIt = Join-Path $Stage 'sayit'
if (Test-Path -LiteralPath $legacySayIt) { Remove-Item -LiteralPath $legacySayIt -Recurse -Force }
Copy-Item (Join-Path (Join-Path $PSScriptRoot 'assets') 'PurgeLegacyVoice.ps1') (Join-Path $Stage 'PurgeLegacyVoice.ps1') -Force

# 内置文枢语音（SayIt 源码集成构建）整树进入 voice\，不再捆绑官方安装器。
$voice = Join-Path $Stage 'voice'
if (Test-Path -LiteralPath $voice) { Remove-Item -LiteralPath $voice -Recurse -Force }
New-Item -ItemType Directory -Path $voice -Force | Out-Null
foreach ($entry in Get-ChildItem -LiteralPath $VoicePayload -Force) {
  Copy-Item -LiteralPath $entry.FullName -Destination (Join-Path $voice $entry.Name) -Recurse -Force
}
$voiceRequired = @('WenshuVoice.exe','context-probe.exe','sayit-llm.exe','ggml.dll','ggml-vulkan.dll','ggml-base.dll',
  'onnxruntime.dll','onnxruntime_providers_shared.dll','sherpa-onnx-c-api.dll','sherpa-onnx-cxx-api.dll','transcribe.dll',
  'resources\ocr\PP-OCRv6_tiny_det.mnn','resources\ocr\PP-OCRv6_tiny_rec.mnn','resources\ocr\ppocr_keys_v6_tiny.txt',
  'resources\licenses\GPL-3.0.txt','LICENSE')
foreach ($name in $voiceRequired) {
  $p = Join-Path $voice $name
  if (-not (Test-Path -LiteralPath $p) -or (Get-Item -LiteralPath $p).Length -eq 0) { throw ('内置语音载荷缺少文件: ' + $name) }
}
foreach ($stale in @('SayIt_2.2.7_x64-setup.exe','SayIt_2.3.0_x64-setup.exe')) {
  $hit = Get-ChildItem -LiteralPath $Stage -Recurse -File -Filter $stale -ErrorAction SilentlyContinue
  if ($hit) { throw ('发布载荷仍包含外部 SayIt 安装器: ' + ($hit.FullName -join ', ')) }
}
# voice\ 是独立组件树：生成自己的 SHA256SUMS.txt，供安装前逐文件校验与运行后自检使用。
$voiceFiles = Get-ChildItem -LiteralPath $voice -Recurse -File | Where-Object { $_.Name -ne 'SHA256SUMS.txt' } | Sort-Object FullName
$voiceSums = foreach ($vf in $voiceFiles) { ((Get-FileHash -LiteralPath $vf.FullName -Algorithm SHA256).Hash.ToLowerInvariant() + '  ' + $vf.FullName.Substring($voice.Length + 1)) }
$voiceSums | Set-Content -Path (Join-Path $voice 'SHA256SUMS.txt') -Encoding utf8
function Update-Manifest($dir) {
  $files = Get-ChildItem $dir -Recurse -File | Where-Object { $_.Name -ne "SHA256SUMS.txt" -and $_.Name -ne "build-info.json" } | Sort-Object FullName
  $lines = foreach ($f in $files) { ((Get-FileHash $f.FullName -Algorithm SHA256).Hash + "  " + $f.FullName.Substring($dir.Length + 1)) }
  $lines | Set-Content -Path (Join-Path $dir "SHA256SUMS.txt") -Encoding utf8
  return @($lines).Count
}
$total = Update-Manifest $Stage
$voiceCount = @(Get-ChildItem -LiteralPath $voice -Recurse -File).Count
$infoPath = Join-Path $Stage "build-info.json"
$info = Get-Content $infoPath -Raw | ConvertFrom-Json
$info.sourceFileCount = $total
$info.sourceTotalBytes = (Get-ChildItem $Stage -Recurse -File | Where-Object { $_.Name -notin @('SHA256SUMS.txt','build-info.json') } | Measure-Object Length -Sum).Sum
$info | Add-Member -NotePropertyName modelLayout -NotePropertyValue 'shared-readonly-program-data' -Force
$info | Add-Member -NotePropertyName nativeRuntime -NotePropertyValue $nativeLock -Force
$info | Add-Member -NotePropertyName modelFallback -NotePropertyValue 'relative model lookup falls back to shared data for non-ASCII Windows user paths' -Force
$info | Add-Member -NotePropertyName sayItSource -NotePropertyValue $null -Force
$voiceSourcePath = Join-Path $voice 'source.json'
if (-not (Test-Path -LiteralPath $voiceSourcePath)) { throw 'Voice payload must include source.json with the exact source commit.' }
$voiceSource = Get-Content -LiteralPath $voiceSourcePath -Raw | ConvertFrom-Json
if ($voiceSource.commit -notmatch '^[0-9a-f]{40}$' -or $voiceSource.repository -ne 'SeanWang114514/say-it') { throw 'Invalid voice source provenance.' }
$info | Add-Member -NotePropertyName voiceSource -NotePropertyValue $voiceSource -Force
$info | Add-Member -NotePropertyName voiceIntegration -NotePropertyValue ([ordered]@{ mode='builtin-source-integration'; binary='voice\WenshuVoice.exe'; upstream='henjicc/say-it 2.2.12'; license='GPL-3.0-only'; installer='none'; files=$voiceCount; exeSha256=(Get-FileHash -LiteralPath (Join-Path $voice 'WenshuVoice.exe') -Algorithm SHA256).Hash.ToLowerInvariant() }) -Force
$info | ConvertTo-Json -Depth 5 | Set-Content -Path $infoPath -Encoding utf8
Write-Host ("manifest rebuilt: " + $total + " files, " + $voiceCount + " voice entries")

if (-not $SkipZip) {
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  New-Item -ItemType Directory -Path $Out -Force | Out-Null
  $zip = Join-Path $Out ('WenshuIME-' + $Version + '.zip')
  if (Test-Path $zip) { Remove-Item $zip -Force }
  [IO.Compression.ZipFile]::CreateFromDirectory($Stage,$zip,[IO.Compression.CompressionLevel]::Optimal,$false)
  Write-Host ('zip: ' + $zip)
}
if (-not $SkipExe) {
  $iss = Join-Path $PSScriptRoot 'RimeVMenu.iss'
  $iscc = Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe'; if (-not (Test-Path $iscc)) { $iscc = 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe' }
  if (-not (Test-Path $iscc)) { throw 'ISCC.exe not found' }
  & $iscc ("/DMyAppVersion=" + $Version) $iss
  if ($LASTEXITCODE -ne 0) { throw "ISCC failed: $LASTEXITCODE" }
  $exe = Join-Path $Out ('WenshuIME-Setup-' + $Version + '.exe')
  if (-not (Test-Path $exe)) { throw "installer not produced: $exe" }
  Write-Host ('exe: ' + $exe)
}
if (-not $KeepStage) {
  foreach ($x in @($Stage, $FullOut)) { if (Test-Path $x) { Remove-Item -LiteralPath $x -Recurse -Force -ErrorAction SilentlyContinue } }
  Write-Host "versioned stage/out-full cleaned (use -KeepStage to keep them)"
}
Get-ChildItem $Out -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like ('*' + $Version + '*') } | ForEach-Object {
  $h=(Get-FileHash $_.FullName -Algorithm SHA256).Hash
  Write-Host ("{0} {1:N1} MB sha256={2}" -f $_.Name,($_.Length/1MB),$h)
}
