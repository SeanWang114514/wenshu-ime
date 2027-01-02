param(
  [Parameter(Mandatory=$true)][string]$ZipPath,
  [Parameter(Mandatory=$true)][string]$ReportPath
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $ZipPath).Path)
try {
  $entries = @{}
  foreach ($entry in $zip.Entries) {
    $name = $entry.FullName.Replace('\','/')
    if ($entries.ContainsKey($name)) { throw ('Duplicate entry: ' + $name) }
    $entries[$name] = $entry
  }
  function Read-ZipText([string]$Name) {
    if (-not $entries.ContainsKey($Name)) { throw ('Missing entry: ' + $Name) }
    $reader = New-Object IO.StreamReader($entries[$Name].Open(), [Text.Encoding]::UTF8)
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
  }
  function Assert-Manifest([string]$Name, [string]$Prefix) {
    $checked = 0
    $seen = @{}
    foreach ($line in ((Read-ZipText $Name) -split "`r?`n")) {
      if (-not $line.Trim()) { continue }
      if ($line -notmatch '^([0-9a-fA-F]{64})  (.+)$') { throw ('Bad manifest line in ' + $Name) }
      $expected = $Matches[1].ToLowerInvariant()
      $relative = $Matches[2].Replace('\','/')
      if ($relative -match '(^|/)\.\.(/|$)|^/|:') { throw ('Unsafe manifest path: ' + $relative) }
      $key = $Prefix + $relative
      if ($seen.ContainsKey($key)) { throw ('Duplicate manifest path: ' + $key) }
      $seen[$key] = $true
      if (-not $entries.ContainsKey($key)) { throw ('Missing manifest file: ' + $key) }
      $stream = $entries[$key].Open()
      $sha = [Security.Cryptography.SHA256]::Create()
      try { $actual = ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
      finally { $sha.Dispose(); $stream.Dispose() }
      if ($actual -ne $expected) { throw ('Hash mismatch: ' + $key) }
      $checked++
    }
    if ($checked -eq 0) { throw ('Empty manifest: ' + $Name) }
    return $checked
  }
  $mainCount = Assert-Manifest 'SHA256SUMS.txt' ''
  $voiceCount = Assert-Manifest 'voice/SHA256SUMS.txt' 'voice/'
  if (@($entries.Keys | Where-Object {$_ -match '(?i)(^|/)sayit/|SayIt.*setup.*\.exe$|\.userdb(/|$)'}).Count) {
    throw 'Legacy SayIt installer or user dictionary found.'
  }
  $actualVoiceFiles = @($entries.Keys | Where-Object {$_ -like 'voice/*' -and $_ -ne 'voice/SHA256SUMS.txt' -and -not $_.EndsWith('/')}).Count
  if ($voiceCount -ne $actualVoiceFiles) { throw 'Voice manifest does not cover the entire payload.' }
  $info = (Read-ZipText 'build-info.json') | ConvertFrom-Json
  if ($info.gitDirtyFiles -ne 0) { throw 'Product package was not built from a clean checkout.' }
  $source = (Read-ZipText 'voice/source.json') | ConvertFrom-Json
  if ($source.commit -ne $info.voiceSource.commit) { throw 'Voice source commit mismatch.' }
  $report = [ordered]@{
    checkedAt=(Get-Date).ToString('o'); zip=(Resolve-Path -LiteralPath $ZipPath).Path
    sha256=(Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    entries=$entries.Count; rootManifestFiles=$mainCount; voiceManifestFiles=$voiceCount
    productCommit=$info.gitCommit; gitDirtyFiles=$info.gitDirtyFiles
    voiceSource=$source; legacySayItAbsent=$true; allPassed=$true
  }
  $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $ReportPath -Encoding UTF8
  $report | ConvertTo-Json -Depth 6
} finally { $zip.Dispose() }
