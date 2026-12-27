param(
  [string]$RimeDir = ''
)
# Resolve the user dir when not passed explicitly:
# env override -> 文枢 registry (HKCU\Software\Wenshu\IME) -> %APPDATA%\Wenshu.
# 独立文枢安装不再回退或读取任何小狼毫目录/注册表。
if (-not $RimeDir) { $RimeDir = $env:RIME_DIR }
if (-not $RimeDir) {
  try {
    $reg = Get-ItemProperty -Path 'HKCU:\Software\Wenshu\IME' -Name RimeUserDir -ErrorAction Stop
    if ($reg.RimeUserDir) { $RimeDir = $reg.RimeUserDir }
  } catch {}
}
if (-not $RimeDir) {
  $p = Join-Path $env:APPDATA 'Wenshu'
  if (Test-Path -LiteralPath $p) { $RimeDir = $p }
}
if (-not $RimeDir) { $RimeDir = Join-Path $env:APPDATA 'Wenshu' }
if (-not (Test-Path -LiteralPath $RimeDir) -and (Test-Path -LiteralPath 'D:\rime-sandbox')) { $RimeDir = 'D:\rime-sandbox' }
# Weasel 0.17 in this environment never rebuilds build\<schema>.schema.yaml when
# only *.custom.yaml changed: WeaselDeployer /deploy loads the schemas and then
# silently stops, leaving the previously compiled schema in place. This script
# applies exactly the same three deltas the deployer *would* have applied to the
# compiled schema, so the running IME matches rime_ice.custom.yaml again.
#
# Deltas applied to build\rime_ice.schema.yaml:
#   1. engine/translators loses lua_translator@*clipboard and @*favorite
#      (those lua files were merged into lua_menu.lua / vmenu_core.lua)
#   2. recognizer/patterns loses the clipboard / favorite / vmenu entries
#      (they hijack the `punct` tag for v2 and v3, which killed the original
#       v2 = digit-two variants and v3 = digit-three variants behaviour)
#   3. punctuator/symbols/v2 and v3 get their original lists back from
#      symbols_v.yaml (they had been emptied by an older patch)
#   plus __build_info.timestamps/rime_ice.custom is refreshed so the compiled
#   schema is self-consistent with the .custom.yaml it was derived from.
#
# ASCII-only source on purpose: Windows PowerShell 5.1 parses BOM-less UTF-8
# scripts as ANSI, which corrupts quoting when non-ASCII comments are present.

$ErrorActionPreference = 'Stop'

$build = Join-Path $RimeDir 'build\rime_ice.schema.yaml'
$custom = Join-Path $RimeDir 'rime_ice.custom.yaml'
$symbols = Join-Path $RimeDir 'symbols_v.yaml'

foreach ($p in @($build, $custom, $symbols)) {
  if (-not (Test-Path $p)) { throw "missing required file: $p" }
}

# Weasel can skip merging an edited *.custom.yaml into an existing compiled
# schema. Keep the two scalar settings used by the candidate filters in sync
# explicitly during deployment.
$customText = Get-Content $custom -Raw -Encoding UTF8
$phraseLimit = $null
$meltCompletion = $null
if ($customText -match '(?m)^\s*phrase_first/limit:\s*(\d+)\s*$') {
  $phraseLimit = [int]$Matches[1]
}
if ($customText -match '(?m)^\s*melt_eng/enable_completion:\s*(true|false)\s*$') {
  $meltCompletion = $Matches[1].ToLowerInvariant()
}
$npEnabled = $null
$npMode = $null
if ($customText -match '(?m)^\s*prediction/enabled:\s*(true|false)\s*$') {
  $npEnabled = $Matches[1].ToLowerInvariant()
}
if ($customText -match '(?m)^\s*prediction/mode:\s*(\w+)\s*$') {
  $npMode = $Matches[1].ToLowerInvariant()
}

Copy-Item $build "$build.prebuild-bak" -Force
$raw = Get-Content $build -Raw -Encoding UTF8
$crlf = $raw.Contains("`r`n")
$nl = if ($crlf) { "`r`n" } else { "`n" }
$lines = New-Object System.Collections.Generic.List[string]
foreach ($l in ($raw -split "`r?`n")) { $lines.Add($l) }
if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }

# ---- 1. pull the original v2 / v3 symbol lists out of symbols_v.yaml ----
$svLines = Get-Content $symbols -Encoding UTF8
$v2 = $null; $v3 = $null
foreach ($l in $svLines) {
  if ($l -match "^  'v2':\s*(\[.*\])\s*$") { $v2 = $Matches[1] }
  if ($l -match "^  'v3':\s*(\[.*\])\s*$") { $v3 = $Matches[1] }
}
if (-not $v2 -or -not $v3) { throw "could not read the v2/v3 symbol lists from $symbols" }

$drop = @(
  '    - "lua_translator@*clipboard"',
  '    - "lua_translator@*favorite"',
  '    clipboard: "^v2$"',
  '    favorite: "^v3.*$"',
  '    vmenu: "^v$"',
  # phrase_first (word-first ordering) supersedes long_word_filter; the custom
  # yaml no longer lists it, so drop it from the compiled schema as well.
  '    - "lua_filter@*long_word_filter"'
)

$epoch = [long]((Get-Date (Get-Item $custom).LastWriteTimeUtc -UFormat %s))
$out = New-Object System.Collections.Generic.List[string]
$changes = New-Object System.Collections.Generic.List[string]
# fuzzy_filter must sit FIRST in engine/filters (it has to read the
# spelling-hints comment before corrector clears it). Insert it right before
# the corrector entry if this build schema does not carry it yet.
$addedFuzzy = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*fuzzy_filter"?\s*$') { $addedFuzzy = $true; break }
}
# en_gate (中文模式英文候选开关) sits right after reduce_english_filter.
$addedEn = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*en_gate"?\s*$') { $addedEn = $true; break }
}
# predict_filter (next-candidate bigram prediction) sits right after v_filter,
# before pin_cand_filter, so pins / long words / fav slot 2 stay authoritative.
$addedPred = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*predict_filter"?\s*$') { $addedPred = $true; break }
}
# phrase_first (word-first ordering) sits between v_filter and predict_filter:
# it reorders the raw candidates, then predict / pin_cand get the last word and
# can still push a favourite to position 1.
$addedPhrase = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*phrase_first"?\s*$') { $addedPhrase = $true; break }
}
# grid_guard must stay the LAST filter: it trims whatever the filters before it
# appended. Inserted right before the processors: block.
$addedGuard = $false
# nova_context (punctuation/space-delimited GPT-2 left context) sits after nova_bridge.
$addedCtx = $false
$addedCtxSection = $false
$addedCapture = $false
$addedNFilter = $false
$addedNPSection = $false
$addedMenu = $false
$menuEntry = $null
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*grid_guard"?\s*$') { $addedGuard = $true; break }
}
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*nova_context"?\s*$') { $addedCtx = $true; break }
}
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*prediction_capture"?\s*$') { $addedCapture = $true; break }
}
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_filter@\*prediction_filter"?\s*$') { $addedNFilter = $true; break }
}
foreach ($l in $lines) {
  if ($l -match '^prediction:\s*$') { $addedNPSection = $true; break }
}
foreach ($l in $lines) {
  if ($l -match '^nova_context:\s*$') { $addedCtxSection = $true; break }
}
# Idempotency: if the compiled schema already carries menu_filter AFTER
# prediction_filter (and before grid_guard), leave it alone.
$lineMenu = -1; $linePF = -1; $lineGuard = -1
for ($i = 0; $i -lt $lines.Count; $i++) {
  if ($lines[$i] -match 'lua_filter@\*menu_filter') { $lineMenu = $i }
  if ($lines[$i] -match 'lua_filter@\*prediction_filter') { $linePF = $i }
  if ($lines[$i] -match 'lua_filter@\*grid_guard') { $lineGuard = $i }
}
if ($lineMenu -ge 0 -and $linePF -ge 0 -and $lineMenu -gt $linePF -and
    ($lineGuard -lt 0 -or $lineMenu -lt $lineGuard)) {
  $addedMenu = $true
}
# num_live_proc / num_live_trans: 数字常用词候选（num_phrase.txt 谐音表已停用）。
# processor 必须排在 smart_punct 之后（v 菜单/选字/标点先处理，普通数字才轮到我们）。
$addedNumProc = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_processor@\*num_live_proc"?\s*$') { $addedNumProc = $true; break }
}
$addedNumTrans = $false
foreach ($l in $lines) {
  if ($l -match '^\s+- "?lua_translator@\*num_live_trans"?\s*$') { $addedNumTrans = $true; break }
}
foreach ($l in $lines) {
  if (-not $addedFuzzy -and $l -match '^(\s+)- "?lua_filter@\*corrector"?\s*$') {
    $out.Add("$($Matches[1])- `"lua_filter@*fuzzy_filter`"")
    $changes.Add('added fuzzy_filter before corrector')
    $addedFuzzy = $true
    $out.Add($l)
    continue
  }
  if (-not $addedNumProc -and $l -match '^(\s+)- "?lua_processor@\*smart_punct"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_processor@*num_live_proc`"")
    $changes.Add('added num_live_proc after smart_punct')
    $addedNumProc = $true
    continue
  }
  if (-not $addedNumTrans -and $l -match '^(\s+)- "?lua_translator@\*date_translator"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_translator@*num_live_trans`"")
    $changes.Add('added num_live_trans after date_translator')
    $addedNumTrans = $true
    continue
  }
  if (-not $addedPred -and $l -match '^(\s+)- "?lua_filter@\*v_filter"?\s*$') {
    $out.Add($l)
    if (-not $addedPhrase) {
      $out.Add("$($Matches[1])- `"lua_filter@*phrase_first`"")
      $changes.Add('added phrase_first after v_filter')
      $addedPhrase = $true
    }
    $out.Add("$($Matches[1])- `"lua_filter@*predict_filter`"")
    $changes.Add('added predict_filter after v_filter')
    $addedPred = $true
    continue
  }
  if (-not $addedPhrase -and $l -match '^(\s+)- "?lua_filter@\*v_filter"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*phrase_first`"")
    $changes.Add('added phrase_first after v_filter')
    $addedPhrase = $true
    continue
  }
  if (-not $addedEn -and $l -match '^(\s+)- "?lua_filter@\*reduce_english_filter"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*en_gate`"")
    $changes.Add('added en_gate after reduce_english_filter')
    $addedEn = $true
    continue
  }
  if (-not $addedCtx -and $l -match '^(\s+)- "?lua_filter@\*nova_bridge"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*nova_context`"")
    $changes.Add('added nova_context after nova_bridge')
    $addedCtx = $true
    continue
  }
  if (-not $addedCapture -and $l -match '^(\s+)- "?lua_filter@\*nova_context"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*prediction_capture`"")
    $changes.Add('added prediction_capture after nova_context')
    $addedCapture = $true
    continue
  }
  if (-not $addedNFilter -and $l -match '^(\s+)- "?lua_filter@\*nova_weight"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*prediction_filter`"")
    $changes.Add('added prediction_filter after nova_weight')
    $addedNFilter = $true
    continue
  }
  if (-not $addedMenu -and $l -match '^(\s+)- "?lua_filter@\*nova_probe"?\s*$') {
    $out.Add($l)
    $out.Add("$($Matches[1])- `"lua_filter@*menu_filter`"")
    $changes.Add('moved menu_filter after prediction_filter')
    $addedMenu = $true
    continue
  }
  if (-not $addedCtxSection -and $l -match '^nova_lm:\s*$') {
    $out.Add('nova_context:')
    $out.Add('  debug: false')
    $out.Add('  enabled: true')
    $out.Add('')
    $changes.Add('added nova_context config section')
    $addedCtxSection = $true
    $out.Add($l)
    continue
  }
  if (-not $addedNPSection -and $l -match '^nova_weight:\s*$') {
    $out.Add('prediction:')
    $out.Add('  enabled: true')
    $out.Add('  mode: hybrid')
    $out.Add('  max_candidates: 12')
    $out.Add('  strength: 0.65')
    $out.Add('  nova_bonus: 3.0')
    $out.Add('  nova_max_gap: 2.5')
    $out.Add('  no_context_strength: 0.35')
    $out.Add('')
    $changes.Add('added prediction config section')
    $addedNPSection = $true
    $out.Add($l)
    continue
  }

  if (-not $addedGuard -and $l -match '^(\s+)processors:\s*$') {
    $out.Add("$($Matches[1])  - `"lua_filter@*grid_guard`"")
    $changes.Add('added grid_guard as last filter')
    $addedGuard = $true
    $out.Add($l)
    continue
  }
  if ($drop -contains $l) { $changes.Add("removed: $($l.Trim())"); continue }
  # menu_filter slices the pool to the visible window; moving it AFTER the neural
  # rerank lets every candidate page see one consistent full-pool order.
  if (-not $addedMenu -and $l -match '^(\s+)- "?lua_filter@\*menu_filter"?\s*$') {
    $changes.Add('removed menu_filter from old position')
    continue
  }
  if ($l -match '^(\s+)v2: \[\]\s*$') { $out.Add("$($Matches[1])v2: $v2"); $changes.Add('restored punctuator/symbols/v2'); continue }
  if ($l -match '^(\s+)v3: \[\]\s*$') { $out.Add("$($Matches[1])v3: $v3"); $changes.Add('restored punctuator/symbols/v3'); continue }
  if ($l -match '^(\s+)rime_ice\.custom:\s*\d+\s*$') { $out.Add("$($Matches[1])rime_ice.custom: $epoch"); $changes.Add("rime_ice.custom -> $epoch"); continue }
  $out.Add($l)
}

# Repair scalar settings in the compiled schema after the structural pass.
# The existing schema normally contains both sections; keeping this pass
# line-based avoids changing unrelated generated YAML.
$section = ''
for ($i = 0; $i -lt $out.Count; $i++) {
  $line = $out[$i]
  if ($line -match '^melt_eng:\s*$') { $section = 'melt'; continue }
  if ($line -match '^phrase_first:\s*$') { $section = 'phrase'; continue }
  if ($line -match '^prediction:\s*$') { $section = 'prediction'; continue }
  if ($line -match '^nova_bridge:\s*$') { $section = 'bridge'; continue }
  if ($line -match '^nova_weight:\s*$') { $section = 'weight'; continue }
  if ($line -match '^\S') { $section = '' }
  if ($section -eq 'melt' -and $null -ne $meltCompletion -and
      $line -match '^\s+enable_completion:\s*') {
    $out[$i] = "  enable_completion: $meltCompletion"
    $changes.Add("melt_eng.enable_completion -> $meltCompletion")
  }
  if ($section -eq 'phrase' -and $null -ne $phraseLimit -and
      $line -match '^\s+limit:\s*') {
    $out[$i] = "  limit: $phraseLimit"
    $changes.Add("phrase_first.limit -> $phraseLimit")
  }
  if ($section -eq 'prediction' -and $null -ne $npEnabled -and
      $line -match '^\s+enabled:\s*') {
    $out[$i] = "  enabled: $npEnabled"
    $changes.Add("prediction.enabled -> $npEnabled")
  }
  if ($section -eq 'prediction' -and $null -ne $npMode -and
      $line -match '^\s+mode:\s*') {
    $out[$i] = "  mode: $npMode"
    $changes.Add("prediction.mode -> $npMode")
  }
  if ($section -eq 'bridge' -and $line -match '^\s+global_pool:\s*') {
    $out[$i] = '  global_pool: true'
    $changes.Add('nova_bridge.global_pool -> true')
  }
  if ($section -eq 'weight' -and $line -match '^\s+(global_pool|guard_only):\s*') {
    $out[$i] = "  $($Matches[1]): true"
    $changes.Add("nova_weight.$($Matches[1]) -> true")
  }
}

# Scalar-only settings the deployer failed to merge from custom.yaml.
# Insert them right after `enabled:` in the corresponding section when absent.
for ($i = 0; $i -lt $out.Count; $i++) {
  $line = $out[$i]
  if ($line -match '^nova_bridge:\s*$') {
    $sec = 'bridge'; $end = $i + 1
    while ($end -lt $out.Count -and $out[$end] -match '^\s') { $end++ }
    $has = $false
    for ($j = $i + 1; $j -lt $end; $j++) { if ($out[$j] -match '^\s+global_pool:') { $has = $true } }
    if (-not $has) {
      $out.Insert($end, '  global_pool: true')
      $changes.Add('added nova_bridge.global_pool: true')
      $i = $end
    }
  }
  if ($line -match '^nova_weight:\s*$') {
    $end = $i + 1
    while ($end -lt $out.Count -and $out[$end] -match '^\s') { $end++ }
    $ins = New-Object 'System.Collections.Generic.List[string]'
    foreach ($k in @('global_pool', 'guard_only')) {
      $has = $false
      for ($j = $i + 1; $j -lt $end; $j++) { if ($out[$j] -match "^\s+${k}:") { $has = $true } }
      if (-not $has) { $ins.Add("  ${k}: true"); $changes.Add("added nova_weight.${k}: true") }
    }
    if ($ins.Count -gt 0) {
      $out.InsertRange($end, $ins)
      $i = $end + $ins.Count - 1
    }
  }
}

# Sync all scalar runtime settings from rime_ice.custom.yaml into the
# compiled schema. The Weasel/文枢 deployer can skip merging custom changes
# when the schema already exists, which used to leave beam/context/debug and
# newer prediction keys stale after edits.
$syncSections = @('nova_lm', 'nova_context', 'prediction', 'nova_bridge',
                  'nova_weight', 'radical_lookup', 'melt_eng', 'phrase_first', 'menu')
$desired = @{}
foreach ($l in ($customText -split "`r?`n")) {
  if ($l -match '^\s{2}([A-Za-z0-9_]+)/([A-Za-z0-9_]+):\s*(.*?)\s*$') {
    $sec = $Matches[1]; $key = $Matches[2]; $val = $Matches[3].Trim()
    if (-not ($val.StartsWith('"') -and $val.EndsWith('"'))) {
      $val = ($val -replace '\s+#.*$', '').Trim()
    }
    if (($syncSections -contains $sec) -and $val -ne '') {
      $desired["$sec/$key"] = $val
    }
  }
}

function Set-CompiledScalar {
  param(
    [System.Collections.Generic.List[string]]$Lines,
    [string]$Section,
    [string]$Key,
    [string]$Value
  )
  $start = -1
  for ($i = 0; $i -lt $Lines.Count; $i++) {
    if ($Lines[$i] -match ('^' + [regex]::Escape($Section) + ':[ \t]*$')) {
      $start = $i
      break
    }
  }
  if ($start -lt 0) {
    if ($Lines.Count -gt 0 -and $Lines[$Lines.Count - 1].Trim() -ne '') { $Lines.Add('') }
    $Lines.Add("${Section}:")
    $Lines.Add("  ${Key}: ${Value}")
    return $true
  }
  $end = $start + 1
  while ($end -lt $Lines.Count -and $Lines[$end] -match '^[ \t]+') { $end++ }
  for ($j = $start + 1; $j -lt $end; $j++) {
    if ($Lines[$j] -match ('^([ \t]+)' + [regex]::Escape($Key) + ':[ \t]*(.*)$')) {
      $want = "$($Matches[1])${Key}: ${Value}"
      if ($Lines[$j] -ne $want) {
        $Lines[$j] = $want
        return $true
      }
      return $false
    }
  }
  $Lines.Insert($end, "  ${Key}: ${Value}")
  return $true
}

foreach ($flat in ($desired.Keys | Sort-Object)) {
  $parts = $flat -split '/', 2
  $changed = Set-CompiledScalar $out $parts[0] $parts[1] $desired[$flat]
  if ($changed) { $changes.Add("synced $flat = $($desired[$flat])") }
}

# engine/filters in custom.yaml is the canonical order: when a compiled
# schema was built by an older deployer, rebuild the list from the custom
# source so Nova/水杉/badge/weight ordering cannot drift silently.
$customFilterList = New-Object System.Collections.Generic.List[string]
$inFilters = $false
foreach ($l in ($customText -split "`r?`n")) {
  if ($l -match '^\s{2}engine/filters:\s*$') { $inFilters = $true; continue }
  if (-not $inFilters) { continue }
  if ($l -match '^\s*$' -or $l -match '^\s*#') { continue }
  if ($l -match '^\s{4}-\s+(.+?)\s*$') {
    $item = $Matches[1].Trim()
    $item = ($item -replace '\s+#.*$', '').Trim()
    if ($item.Length -ge 2 -and
        (($item.StartsWith('"') -and $item.EndsWith('"')) -or
         ($item.StartsWith("'") -and $item.EndsWith("'")))) {
      $item = $item.Substring(1, $item.Length - 2)
    }
    if ($item -ne '') { $customFilterList.Add($item) }
  } else {
    break
  }
}
if ($customFilterList.Count -lt 10) { throw "could not parse engine/filters from $custom" }

$engineLine = -1
for ($i = 0; $i -lt $out.Count; $i++) {
  if ($out[$i] -match '^engine:\s*$') { $engineLine = $i; break }
}
if ($engineLine -lt 0) { throw "engine: section missing in $build" }
$filtersLine = -1
for ($i = $engineLine + 1; $i -lt $out.Count; $i++) {
  if ($out[$i] -match '^\S') { break }
  if ($out[$i] -match '^[ \t]+filters:\s*$') { $filtersLine = $i; break }
}
if ($filtersLine -lt 0) { throw "engine/filters missing in $build" }
$filtersEnd = $filtersLine + 1
while ($filtersEnd -lt $out.Count -and $out[$filtersEnd] -match '^[ \t]{4}\S') { $filtersEnd++ }
$newFilterLines = New-Object System.Collections.Generic.List[string]
foreach ($item in $customFilterList) {
  $escaped = $item.Replace('"', '\"')
  $newFilterLines.Add("    - `"$escaped`"")
}
$out.RemoveRange($filtersLine + 1, $filtersEnd - ($filtersLine + 1))
$out.InsertRange($filtersLine + 1, $newFilterLines)
$changes.Add("synced engine/filters from custom ($($customFilterList.Count) entries)")

$text = ($out -join $nl) + $nl
# Atomic replace. rime.dll recompiles/reads this file from other processes
# (engine start, deploy). Writing in place leaves a window where the file is
# truncated or half-written; yaml-cpp then fails with "illegal map value" and
# that session runs without any lua filter/translator.
$tmp = "$build.tmp-$PID"
[IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding $false))
if ([IO.File]::Exists($build)) {
  try { [IO.File]::Replace($tmp, $build, $null) }
  catch { Move-Item -LiteralPath $tmp -Destination $build -Force }
} else {
  Move-Item -LiteralPath $tmp -Destination $build -Force
}

"patched: $build"
"line ending: $(if ($crlf) { 'CRLF' } else { 'LF' })"
foreach ($c in $changes) { "  $c" }

# ---- verification ----
# NOTE: -match on an array returns the matching ELEMENTS, so the text must be
# joined first; otherwise a successful match still yields a truthy result list.
$verify = (Get-Content $build -Encoding UTF8) -join "`n"
$bad = @()
if ($verify -match 'lua_translator@\*(clipboard|favorite)') { $bad += 'clipboard/favorite translator still present' }
if ($verify -match '(?m)^\s+(clipboard|favorite|vmenu):') { $bad += 'stale recognizer pattern still present' }
if ($verify -match '(?m)^\s+v[23]: \[\]\s*$') { $bad += 'v2/v3 still empty' }
if ($verify -notmatch 'lua_processor@\*menu_processor') { $bad += 'menu_processor missing' }
if ($verify -notmatch 'lua_filter@\*menu_filter') { $bad += 'menu_filter missing' }
if ($verify -notmatch 'lua_filter@\*fuzzy_filter') { $bad += 'fuzzy_filter missing' }
if ($verify -notmatch 'lua_filter@\*en_gate') { $bad += 'en_gate missing' }
if ($verify -notmatch 'lua_filter@\*predict_filter') { $bad += 'predict_filter missing' }
if ($verify -notmatch 'lua_filter@\*phrase_first') { $bad += 'phrase_first missing' }
if ($verify -notmatch 'lua_filter@\*grid_guard') { $bad += 'grid_guard missing' }
if ($verify -notmatch 'lua_filter@\*nova_context') { $bad += 'nova_context missing' }
if ($verify -notmatch '(?m)^nova_context:\s*$') { $bad += 'nova_context config missing' }
if ($verify -notmatch 'lua_filter@\*prediction_capture') { $bad += 'prediction_capture missing' }
if ($verify -notmatch 'lua_filter@\*prediction_filter') { $bad += 'prediction_filter missing' }
if ($verify -notmatch '(?m)^prediction:\s*$') { $bad += 'prediction config missing' }
$fStart = -1
for ($i = 0; $i -lt $out.Count; $i++) { if ($out[$i] -match '^\s+filters:\s*$') { $fStart = $i; break } }
$fEnd = $fStart + 1
while ($fEnd -lt $out.Count -and $out[$fEnd] -match '^ {4}\S') { $fEnd++ }
$slice = $out.GetRange($fStart, [Math]::Max(0, $fEnd - $fStart))
$idxMenu = -1; $idxPF = -1; $idxGuard = -1
for ($i = 0; $i -lt $slice.Count; $i++) {
  if ($slice[$i] -match 'lua_filter@\*menu_filter') { $idxMenu = $i }
  if ($slice[$i] -match 'lua_filter@\*prediction_filter') { $idxPF = $i }
  if ($slice[$i] -match 'lua_filter@\*grid_guard') { $idxGuard = $i }
}
if ($idxMenu -ge 0 -and $idxPF -ge 0 -and $idxMenu -lt $idxPF) { $bad += 'menu_filter must follow prediction_filter' }
if ($idxGuard -ge 0 -and $idxMenu -ge 0 -and $idxMenu -gt $idxGuard) { $bad += 'grid_guard must be after menu_filter' }
if ($verify -notmatch 'lua_processor@\*num_live_proc') { $bad += 'num_live_proc missing' }
if ($verify -notmatch 'lua_translator@\*num_live_trans') { $bad += 'num_live_trans missing' }
if ($verify -match 'lua_filter@\*long_word_filter') { $bad += 'stale long_word_filter still present' }
if ($verify -notmatch 'lua_translator@\*lua_menu') { $bad += 'lua_menu missing' }

# Verify the custom -> compiled scalar mirror and exact filter order.
foreach ($flat in ($desired.Keys | Sort-Object)) {
  $parts = $flat -split '/', 2
  $pat = '(?m)^' + [regex]::Escape($parts[0]) + ':[ \t]*\r?\n' +
         '(?:[ \t]+[^\r\n]*\r?\n)*?' +
         '[ \t]+' + [regex]::Escape($parts[1]) + ':[ \t]*' +
         [regex]::Escape($desired[$flat]) + '[ \t]*(?:#.*)?$'
  if ($verify -notmatch $pat) { $bad += "custom setting not synced: $flat" }
}
$verifyFilters = New-Object System.Collections.Generic.List[string]
$inVerifyFilters = $false
foreach ($line in ($verify -split "`n")) {
  if ($line -match '^[ \t]+filters:\s*$') { $inVerifyFilters = $true; continue }
  if (-not $inVerifyFilters) { continue }
  if ($line -match '^[ \t]{4}-\s+(.+?)\s*$') {
    $item = $Matches[1].Trim()
    if ($item.Length -ge 2 -and $item.StartsWith('"') -and $item.EndsWith('"')) {
      $item = $item.Substring(1, $item.Length - 2)
    }
    $verifyFilters.Add($item)
  } elseif ($line -match '^[ \t]{2}[A-Za-z0-9_]+:' -or $line -match '^\S') {
    break
  }
}
if (($verifyFilters -join '|') -ne ($customFilterList -join '|')) {
  $bad += 'engine/filters must match custom.yaml order'
}
if ($bad.Count -eq 0) { 'VERIFY OK' } else { foreach ($x in $bad) { "VERIFY FAIL: $x" }; exit 1 }
