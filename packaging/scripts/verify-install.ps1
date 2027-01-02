param([string]$ProgramDir, [string]$UserDataDir, [switch]$SkipRegistry, [switch]$SkipProcess, [switch]$SourceRehearsal)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'install.ps1') -LibraryOnly
$clsid = '{5FF6AD10-5FCD-4B90-9B5F-F4FF59DCB59E}'
$progDir = if ($ProgramDir) { $ProgramDir } else { Join-Path $env:ProgramFiles 'Wenshu' }
$imeKey = 'HKCU:\Software\Wenshu\IME'
$userDir = $UserDataDir
if (-not $userDir -and $SourceRehearsal) { $userDir = Join-Path $progDir 'user' }
if (-not $userDir -and -not $SkipRegistry -and (Test-Path $imeKey)) { $userDir = (Get-ItemProperty $imeKey).RimeUserDir }
if (-not $userDir) { $userDir = Join-Path $env:APPDATA 'Wenshu' }
'== 文枢输入法安装自检 =='
$accept = @()
function Mark([string]$name,[bool]$ok,[string]$detail){
  $script:accept += [pscustomobject]@{ Name=$name; Ok=$ok; Detail=$detail }
  "{0}: {1} | {2}" -f $(if($ok){'PASS'}else{'FAIL'}), $name, $detail
}
$progOk = Test-Path -LiteralPath $progDir
Mark 'PROGRAM_DIR' $progOk ("path=" + $progDir)
$coreNames = @('wenshu.dll','wenshux64.dll','WenshuServer.exe','WenshuDeployer.exe','WenshuSetup.exe','rime.dll')
$binDir = if ($SourceRehearsal) { Join-Path $progDir 'bin' } else { $progDir }
$missingCore = @($coreNames | Where-Object { -not (Test-Path (Join-Path $binDir $_)) })
Mark 'CORE_BINARIES' ($missingCore.Count -eq 0) ("dir=" + $binDir + " missing=" + ($missingCore -join ','))
Mark 'USER_DIR' (Test-Path -LiteralPath $userDir) ("path=" + $userDir)
$dataDir = if ($SourceRehearsal) { Join-Path $progDir 'shared' } else { Join-Path $progDir 'data' }
foreach ($a in $modelRuntime) {
  $p = Join-Path $dataDir $a.Name
  $actual = if ([IO.File]::Exists($p)) { (Get-WenshuFileHash $p).ToLowerInvariant() } else { '(missing)' }
  $name = if ($a.Name -eq 'nova_lm\gpt2.gguf') { 'GPT2_MODEL' } else {
    'MODEL_' + (($a.Name -replace '[^A-Za-z0-9]','_').Trim('_')).ToUpperInvariant()
  }
  Mark $name ($actual -eq $a.Hash) ("path=" + $p + " expected=" + $a.Hash + " actual=" + $actual)
}
foreach ($a in $neuralRuntime) {
  $baseDir = if ($a.Root -eq 'shared') { $dataDir } else { $userDir }
  $p = Join-Path $baseDir $a.Name
  $actual = if ([IO.File]::Exists($p)) { (Get-WenshuFileHash $p).ToLowerInvariant() } else { '(missing)' }
  $name = 'NEURAL_' + (($a.Name -replace '[^A-Za-z0-9]','_').Trim('_')).ToUpperInvariant()
  Mark $name ($actual -eq $a.Hash) ("path=" + $p + " expected=" + $a.Hash + " actual=" + $actual)
}
$schemaPath = Join-Path (Join-Path $userDir 'build') 'rime_ice.schema.yaml'
if ($SourceRehearsal) {
  Mark 'COMPILED_SCHEMA_SKIPPED' $true 'SourceRehearsal set; compiled schema is produced by WenshuDeployer at install time'
  Mark 'NOVA_LM_FILTER_SKIPPED' $true 'SourceRehearsal set; compiled schema filter check intentionally not evaluated'
} else {
  Mark 'COMPILED_SCHEMA' (Test-Path -LiteralPath $schemaPath) ("path=" + $schemaPath)
  if (Test-Path -LiteralPath $schemaPath) {
    Mark 'NOVA_LM_FILTER' ([bool](Select-String -LiteralPath $schemaPath -Pattern 'nova_lm_filter' -SimpleMatch -Quiet)) ("path=" + $schemaPath)
  } else {
    Mark 'NOVA_LM_FILTER' $false 'compiled schema missing'
  }
}
if ($SkipRegistry) {
  Mark 'REGISTRY_SKIPPED' $true 'SkipRegistry set; HKCU/HKLM/TSF checks intentionally not evaluated'
} else {
  $regUserDir = $null
  if (Test-Path $imeKey) { $regUserDir = (Get-ItemProperty $imeKey -ErrorAction SilentlyContinue).RimeUserDir }
  Mark 'WENSHU_IME_KEY' ((-not [string]::IsNullOrWhiteSpace($regUserDir)) -and ($regUserDir -eq $userDir)) ("expected=" + $userDir + " actual=" + $regUserDir)
  Mark 'TSF_CLSID' (Test-Path ("Registry::HKEY_CLASSES_ROOT\CLSID\$clsid")) ("clsid=" + $clsid)
}
if ($SkipProcess) {
  Mark 'PROCESS_SKIPPED' $true 'SkipProcess set; live process check intentionally not evaluated'
} else {
  # 服务端由提权安装启动，非提权自检读不到 Path；名字存在且安装目录里有这个文件即视为在跑。
  $serverExe = Join-Path $progDir 'WenshuServer.exe'
  $serverOk = $false
  foreach ($proc in @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue)) {
    if ($proc.Path) { if ($proc.Path -eq $serverExe) { $serverOk = $true } }
    elseif ([IO.File]::Exists($serverExe)) { $serverOk = $true }
  }
  Mark 'WENSHU_SERVER_PROCESS' $serverOk $progDir
}
$toolDir = if ($SourceRehearsal) { Join-Path $progDir 'tools' } else { $progDir }
$uiPath = Join-Path $toolDir 'VMenuSettings.exe'
$checks = @{ 'VMenuSettings.exe'='UI_EXE_HASH'; 'wenshu-tray.exe'='TRAY_EXE_HASH'; 'brand.ico'='BRAND_ICON_HASH'; 'zh.ico'='ZH_ICON_HASH'; 'en.ico'='EN_ICON_HASH'; 'caps.ico'='CAPS_ICON_HASH' }
try {
  foreach ($tool in Get-WenshuToolHashes $toolDir) {
    Mark $checks[$tool.Name] $tool.Ok ("$($tool.Name) expected=$($tool.Expected) actual=$($tool.Actual)")
  }
} catch { Mark 'TOOL_MANIFEST' $false $_.Exception.Message }
Mark 'SETTINGS_BACKEND_PRESENT' ([IO.File]::Exists((Join-Path $toolDir 'VMenuSettings.exe'))) $toolDir
# 内置文枢语音：检查随包可执行文件、运行库、OCR 与许可证；旧 SayIt 安装器/桥接不得存在。
$voiceDir = Join-Path $progDir 'voice'
$voiceRequired = @('WenshuVoice.exe','context-probe.exe','sayit-llm.exe','ggml.dll','ggml-vulkan.dll','ggml-base.dll',
  'onnxruntime.dll','onnxruntime_providers_shared.dll','sherpa-onnx-c-api.dll','sherpa-onnx-cxx-api.dll','transcribe.dll',
  'resources\ocr\PP-OCRv6_tiny_det.mnn','resources\ocr\PP-OCRv6_tiny_rec.mnn','resources\ocr\ppocr_keys_v6_tiny.txt',
  'resources\licenses\GPL-3.0.txt','LICENSE')
$voiceMissing = @($voiceRequired | Where-Object { -not [IO.File]::Exists((Join-Path $voiceDir $_)) -or (Get-Item -LiteralPath (Join-Path $voiceDir $_)).Length -eq 0 })
Mark 'VOICE_BUILTIN_FILES' ($voiceMissing.Count -eq 0) ("dir=" + $voiceDir + " missing=" + ($voiceMissing -join ','))
$voiceHashPath = Join-Path $voiceDir 'SHA256SUMS.txt'
$voiceHashBad = @()
if ([IO.File]::Exists($voiceHashPath)) {
  foreach ($line in Get-Content -LiteralPath $voiceHashPath -Encoding UTF8) {
    if (-not $line.Trim()) { continue }
    if ($line -notmatch '^([0-9a-fA-F]{64})  (.+)$') { $voiceHashBad += ('bad-line'); continue }
    $expected = $Matches[1].ToLowerInvariant(); $rel = $Matches[2]
    $p = Join-Path $voiceDir $rel
    $actual = if ([IO.File]::Exists($p)) { (Get-WenshuFileHash $p).ToLowerInvariant() } else { '(missing)' }
    if ($actual -ne $expected) { $voiceHashBad += $rel }
  }
  Mark 'VOICE_HASH_MANIFEST' ($voiceHashBad.Count -eq 0) ("entries-bad=" + ($voiceHashBad -join ','))
} else {
  Mark 'VOICE_HASH_MANIFEST' $false ("missing " + $voiceHashPath)
}
$legacySayItDir = Join-Path $progDir 'sayit'
$legacyInstaller = @(Get-ChildItem -LiteralPath $progDir -Recurse -File -Filter 'SayIt_*_x64-setup.exe' -ErrorAction SilentlyContinue)
Mark 'SAYIT_LEGACY_ABSENT' ((-not (Test-Path -LiteralPath $legacySayItDir)) -and ($legacyInstaller.Count -eq 0)) ("sayitDir=" + (Test-Path -LiteralPath $legacySayItDir) + " installers=" + $legacyInstaller.Count)
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ($SkipRegistry) {
  Mark 'AUTOSTART_SKIPPED' $true 'SkipRegistry set; registry checks intentionally not evaluated'
} else {
  $values = if (Test-Path -LiteralPath $runKey) { Get-ItemProperty -LiteralPath $runKey }
  $names = @{ WenshuVMenuWatcher='AUTOSTART_SETTINGS_BACKEND'; WenshuServer='AUTOSTART_SERVER'; WenshuTrayIcon='AUTOSTART_TRAY' }
  foreach ($entry in (Get-WenshuStartup $progDir $userDir).GetEnumerator()) {
    $name = $entry.Key
    Mark $names[$name] ($entry.Value -eq $values.$name) ("key=$name expected=$($entry.Value)")
  }
}

$deployFailed = Join-Path $userDir 'deploy-failed.txt'
Mark 'DEPLOY_NO_FAILURE_MARKER' (-not (Test-Path $deployFailed)) ("path=$deployFailed")

$zh = Join-Path $userDir 'zh.ico'
$en = Join-Path $userDir 'en.ico'
$caps = Join-Path $userDir 'caps.ico'
Mark 'ICON_ZH_PRESENT' (Test-Path $zh) ("path=$zh")
Mark 'ICON_EN_PRESENT' (Test-Path $en) ("path=$en")
Mark 'ICON_CAPS_PRESENT' (Test-Path $caps) ("path=$caps")
$custom = Join-Path $userDir 'rime_ice.custom.yaml'
$customText = if (Test-Path $custom) { Get-Content -LiteralPath $custom -Raw -Encoding UTF8 } else { '' }
Mark 'ICON_SCHEMA_MAPPING' ($customText.Contains('schema/zhung_icon: zh.ico') -and $customText.Contains('schema/ascii_icon: en.ico')) ("path=$custom")

$lua = Join-Path $userDir 'lua\predict_filter.lua'
$luaText = if (Test-Path $lua) { Get-Content -LiteralPath $lua -Raw -Encoding UTF8 } else { '' }
Mark 'PREDICT_STRONG_P_001' ($luaText.Contains('local STRONG_P = 0.001')) ("path=$lua")
$contextLua = Join-Path $userDir 'lua\composition_context.lua'
Mark 'PREDICTION_CONTEXT_MODULE' ([IO.File]::Exists($contextLua)) ("path=$contextLua")
$phrase = Join-Path $userDir 'predict-phrases.txt'
$phraseText = if (Test-Path $phrase) { Get-Content -LiteralPath $phrase -Raw -Encoding UTF8 } else { '' }
Mark 'PREDICT_PHRASE_RULE' ([bool]($phraseText -match '文枢\s+输入法\s+0\.08')) ("path=$phrase")
$builtSchema = Join-Path $userDir 'build\rime_ice.schema.yaml'
$schemaText = if (Test-Path $builtSchema) { Get-Content -LiteralPath $builtSchema -Raw -Encoding UTF8 } else { '' }
if (Test-Path $builtSchema) {
  Mark 'PREDICT_FILTER_IN_SCHEMA' ($schemaText.Contains('predict_filter')) ("path=$builtSchema")
} else {
  Mark 'PREDICT_FILTER_IN_SCHEMA' ($customText.Contains('lua_filter@*predict_filter')) ("built schema absent in source rehearsal; source chain verified in $custom")
}

if ([IO.File]::Exists($uiPath)) {
  $uiBytes = [IO.File]::ReadAllBytes($uiPath)
  $uiText = [Text.Encoding]::Unicode.GetString($uiBytes)
  $uiAscii = [Text.Encoding]::ASCII.GetString($uiBytes)
  $uiUtf8 = [Text.Encoding]::UTF8.GetString($uiBytes)
  Mark 'UI_WENSHU_CONFIG_KEY' ($uiText.Contains('Software\Wenshu\IME') -or $uiAscii.Contains('Software\Wenshu\IME')) ("utf16/ascii marker in $uiPath")
  $brandHit = ($uiText.Contains('小狼毫') -or $uiText.Contains('小狼 v 功能') -or $uiUtf8.Contains('小狼毫') -or $uiUtf8.Contains('小狼 v 功能'))
  Mark 'UI_NO_WEASEL_VISIBLE_BRAND' (-not $brandHit) ("utf16/utf8 marker in $uiPath")
} else {
  Mark 'UI_WENSHU_CONFIG_KEY' $false 'ui exe missing'
  Mark 'UI_NO_WEASEL_VISIBLE_BRAND' $false 'ui exe missing'
}
"== 文枢输入法自检结果 =="
$failed = @($accept | Where-Object { -not $_.Ok })
"ACCEPT_RESULT: $(if($failed.Count -eq 0){'PASS'}else{'FAIL'}) $($accept.Count - $failed.Count)/$($accept.Count)"
if ($failed.Count -gt 0) { foreach($f in $failed){ "  FAILED " + $f.Name + " :: " + $f.Detail } }
"SELFCHECK_EXIT=$([int]($failed.Count -gt 0))"
"== 结束 =="
exit ([int]($failed.Count -gt 0))
