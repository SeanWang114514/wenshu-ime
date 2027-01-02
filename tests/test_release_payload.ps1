param(
  [string]$Stage,
  [string]$ReportPath
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $Stage) { $Stage = Join-Path $repo 'stage\WenshuIME-1.1.11' }
$Stage = (Resolve-Path -LiteralPath $Stage).Path
. (Join-Path $repo 'packaging\scripts\install.ps1') -LibraryOnly

$results = New-Object System.Collections.Generic.List[object]
function Check([string]$Name, [bool]$Ok, [string]$Detail) {
  $entry = [pscustomobject]@{ Name=$Name; Ok=$Ok; Detail=$Detail }
  $results.Add($entry) | Out-Null
  Write-Host ("{0}: {1} | {2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail)
}
function Hash([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return '(missing)' }
  return (Get-WenshuFileHash $Path).ToLowerInvariant()
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('wenshu-release-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $temp | Out-Null
try {
  $assertError = $null
  try { Assert-WenshuPackage $Stage } catch { $assertError = $_.Exception.Message }
  Check 'package_assert' ($null -eq $assertError) $(if ($assertError) { $assertError } else { $Stage })

  $programDir = Join-Path $temp 'ProgramFiles\Wenshu'
  $userDir = Join-Path $temp 'AppData\Wenshu'
  $voiceBlocked = $false
  try {
    Assert-WenshuVoiceIdle $programDir @([pscustomobject]@{Name='WenshuVoice.exe';ExecutablePath=(Join-Path $programDir 'voice\WenshuVoice.exe')})
  } catch { $voiceBlocked = $_.Exception.Message -match '未强制终止语音' }
  Check 'running_voice_blocks_upgrade_and_uninstall' $voiceBlocked 'active bundled voice is never force-killed'
  $independentAccepted = $true
  try {
    Assert-WenshuVoiceIdle $programDir @([pscustomobject]@{Name='WenshuVoice.exe';ExecutablePath=(Join-Path $temp 'IndependentVoice\WenshuVoice.exe')})
  } catch { $independentAccepted = $false }
  Check 'independent_voice_not_touched' $independentAccepted 'other product locations remain independent'
  New-Item -ItemType Directory -Force -Path $programDir,$userDir | Out-Null
  $null = Install-WenshuFiles $Stage $programDir $userDir

  $dataDir = Join-Path $programDir 'data'
  $gpt2 = Join-Path $dataDir 'nova_lm\gpt2.gguf'
  Check 'fresh_gpt2_in_shared_data' ((Hash $gpt2) -eq 'b72e0c8728e05454677373c700aba7860c8595c589d73b39683e3de2671708e3') $gpt2
  $charmap = Join-Path $dataDir 'nova_lm\charmap.tsv'
  Check 'fresh_charmap_in_shared_data' ((Hash $charmap) -eq 'dd2acac0bbf15361653be94d6fe74736f38ed365702b1d7b799167b3366e77a6') $charmap
  Check 'fresh_neural_in_shared_data' ((Hash (Join-Path $dataDir 'neural\sentence-model.safetensors')) -eq '6582643f0aa6f28d07717d752b20adf09f92ae240c6813bc48e35c016df64dfe') $dataDir
  Check 'fresh_user_has_no_duplicate_model' (-not (Test-Path -LiteralPath (Join-Path $userDir 'nova_lm\gpt2.gguf'))) $userDir
  Check 'fresh_composition_context' (Test-Path -LiteralPath (Join-Path $userDir 'lua\composition_context.lua')) $userDir
  $voiceDir = Join-Path $programDir 'voice'
  Check 'fresh_voice_exe' (Test-Path -LiteralPath (Join-Path $voiceDir 'WenshuVoice.exe')) $voiceDir
  Check 'fresh_voice_sidecars' ((Test-Path -LiteralPath (Join-Path $voiceDir 'context-probe.exe')) -and (Test-Path -LiteralPath (Join-Path $voiceDir 'sayit-llm.exe'))) $voiceDir
  Check 'fresh_voice_ocr' (Test-Path -LiteralPath (Join-Path $voiceDir 'resources\ocr\PP-OCRv6_tiny_det.mnn')) $voiceDir
  Check 'fresh_voice_license' ((Test-Path -LiteralPath (Join-Path $voiceDir 'LICENSE')) -and (Test-Path -LiteralPath (Join-Path $voiceDir 'resources\licenses\GPL-3.0.txt'))) $voiceDir
  Check 'fresh_no_legacy_sayit' (-not (Test-Path -LiteralPath (Join-Path $programDir 'sayit'))) $programDir
  Check 'stage_no_sayit_installer' (@(Get-ChildItem -LiteralPath $Stage -Recurse -File -Filter 'SayIt_*_x64-setup.exe' -ErrorAction SilentlyContinue).Count -eq 0) $Stage
  Check 'stage_no_legacy_sayit_dir' (-not (Test-Path -LiteralPath (Join-Path $Stage 'sayit'))) $Stage
  $hardcodedToolHits = @()
  foreach ($toolFile in Get-ChildItem -LiteralPath $programDir -File | Where-Object { $_.Extension -in @('.ps1','.bat') }) {
    $toolText = Get-Content -LiteralPath $toolFile.FullName -Raw -Encoding UTF8
    if ($toolText -match 'D:\\VibeCoding|C:\\Program Files\\Wenshu') { $hardcodedToolHits += $toolFile.Name }
  }
  Check 'tools_no_machine_paths' ($hardcodedToolHits.Count -eq 0) ("hits=" + ($hardcodedToolHits -join ','))
  $defaultCustom = Get-Content -LiteralPath (Join-Path $userDir 'default.custom.yaml') -Raw -Encoding UTF8
  $firstSchema = [regex]::Match($defaultCustom, '(?ms)schema_list:\s*\r?\n\s*-\s*\{schema:\s*([^}]+)\}').Groups[1].Value.Trim()
  Check 'fresh_default_schema_order' ($firstSchema -eq 'rime_ice') ("first=" + $firstSchema)

  $dict = Join-Path $userDir 'cn_dicts\mydict.dict.yaml'
  $custom = Join-Path $userDir 'rime_ice.custom.yaml'
  $userYaml = Join-Path $userDir 'user.yaml'
  $dictOriginal = "user=keep`n"
  $customOriginal = "patch:`n  user/keep: true`n"
  $userOriginal = "previously_selected_schema: melt_eng`n"
  [IO.File]::WriteAllText($dict, $dictOriginal, (New-Object System.Text.UTF8Encoding $false))
  [IO.File]::WriteAllText($custom, $customOriginal, (New-Object System.Text.UTF8Encoding $false))
  [IO.File]::WriteAllText($userYaml, $userOriginal, (New-Object System.Text.UTF8Encoding $false))
  $null = Install-WenshuFiles $Stage $programDir $userDir
  Check 'upgrade_preserves_user_dict' ((Get-Content -LiteralPath $dict -Raw) -eq $dictOriginal) $dict
  Check 'upgrade_preserves_custom_yaml' ((Get-Content -LiteralPath $custom -Raw) -eq $customOriginal) $custom
  Check 'upgrade_preserves_user_yaml' ((Get-Content -LiteralPath $userYaml -Raw) -eq $userOriginal) $userYaml

  $tamper = Join-Path $temp 'tamper-stage'
  Copy-Item -LiteralPath $Stage -Destination $tamper -Recurse -Force
  $tamperGpt2 = Join-Path $tamper 'shared\nova_lm\gpt2.gguf'
  $stream = [IO.File]::Open($tamperGpt2, [IO.FileMode]::Append)
  try { $stream.WriteByte(0) } finally { $stream.Dispose() }
  $tamperError = $null
  try { Assert-WenshuPackage $tamper } catch { $tamperError = $_.Exception.Message }
  Check 'tamper_gpt2_rejected' ([bool](($tamperError -match 'SHA-256') -and ($tamperError -match 'gpt2\.gguf'))) "$tamperError"

  $stream = [IO.File]::Open($tamperGpt2, [IO.FileMode]::Open)
  try { $stream.SetLength($stream.Length - 1) } finally { $stream.Dispose() }
  $tamperLuaPath = Join-Path $tamper 'user\lua\composition_context.lua'
  [IO.File]::AppendAllText($tamperLuaPath, "`n-- tampered`n")
  $tamperLuaError = $null
  try { Assert-WenshuPackage $tamper } catch { $tamperLuaError = $_.Exception.Message }
  Check 'tamper_lua_rejected' ([bool](($tamperLuaError -match 'SHA-256') -and ($tamperLuaError -match 'composition_context\.lua'))) "$tamperLuaError"
  # 先还原被篡改的 Lua，再单独验证 voice\ 内可执行文件被篡改时必须拒绝。
  Copy-Item -LiteralPath (Join-Path $Stage 'user\lua\composition_context.lua') -Destination $tamperLuaPath -Force
  $tamperVoice = Join-Path $tamper 'voice\WenshuVoice.exe'
  $voiceStream = [IO.File]::Open($tamperVoice, [IO.FileMode]::Append)
  try { $voiceStream.WriteByte(0) } finally { $voiceStream.Dispose() }
  $tamperVoiceError = $null
  try { Assert-WenshuPackage $tamper } catch { $tamperVoiceError = $_.Exception.Message }
  Check 'tamper_voice_rejected' ([bool]($tamperVoiceError -match 'WenshuVoice\.exe')) "$tamperVoiceError"
} finally {
  $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
  $cleanupTarget = [IO.Path]::GetFullPath($temp)
  if (-not $cleanupTarget.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Test cleanup path escaped the temporary directory.' }
  Assert-WenshuPath $cleanupTarget
  if (Test-Path -LiteralPath $cleanupTarget) { Remove-Item -LiteralPath $cleanupTarget -Recurse -Force -ErrorAction SilentlyContinue }
}

$failed = @($results | Where-Object { -not $_.Ok })
if ($ReportPath) {
  $reportDir = Split-Path -Parent $ReportPath
  if ($reportDir) { New-Item -ItemType Directory -Force -Path $reportDir | Out-Null }
  $report = [pscustomobject]@{
    stage = $Stage
    generatedAt = (Get-Date).ToString('o')
    total = $results.Count
    passed = $results.Count - $failed.Count
    checks = $results.ToArray()
  }
  $report | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
}
Write-Host ("RESULT: " + ($results.Count - $failed.Count) + '/' + $results.Count)
if ($failed.Count) { exit 1 }
exit 0
