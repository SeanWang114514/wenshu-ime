[CmdletBinding()]
param(
  [string]$AssetPath,
  [string]$LockPath = (Join-Path $PSScriptRoot 'release-assets.lock.json'),
  [string]$SevenZipPath
)
$ErrorActionPreference = 'Stop'
$lock = Get-Content -LiteralPath $LockPath -Raw | ConvertFrom-Json
$release = $lock.release
if (-not $AssetPath) {
  $AssetPath = Join-Path ([IO.Path]::GetTempPath()) $release.asset
  if (-not (Test-Path -LiteralPath $AssetPath)) {
    Write-Host ('Downloading pinned release asset: ' + $release.url)
    Invoke-WebRequest -Uri $release.url -OutFile $AssetPath -UseBasicParsing
  }
}
$AssetPath = (Resolve-Path -LiteralPath $AssetPath).Path
$file = Get-Item -LiteralPath $AssetPath
if ($file.Length -ne [long]$release.sizeBytes) {
  throw ('Asset size mismatch: expected ' + $release.sizeBytes + ', got ' + $file.Length)
}
$actual = (Get-FileHash -LiteralPath $AssetPath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($actual -ne $release.sha256.ToLowerInvariant()) {
  throw ('Asset SHA-256 mismatch: expected ' + $release.sha256 + ', got ' + $actual)
}
Write-Host ('ASSET_VERIFIED ' + $release.tag + ' ' + $file.Length + ' bytes sha256=' + $actual)

if (-not $SevenZipPath) {
  $cmd = Get-Command 7z.exe -ErrorAction SilentlyContinue
  if ($cmd) { $SevenZipPath = $cmd.Source }
  elseif (Test-Path (Join-Path $env:ProgramFiles '7-Zip\7z.exe')) {
    $SevenZipPath = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
  }
}
if (-not $SevenZipPath -or -not (Test-Path -LiteralPath $SevenZipPath)) {
  Write-Warning '7-Zip not found; hash verified, archive inventory checks skipped.'
  exit 0
}
$listing = & $SevenZipPath l -slt $AssetPath
if ($LASTEXITCODE -ne 0) { throw ('7-Zip could not inspect the locked asset (exit ' + $LASTEXITCODE + ')') }
$paths = @($listing | ForEach-Object {
  if ($_ -match '^Path = (.+)$') { $matches[1].Replace('\','/') }
})
foreach ($entry in $lock.archiveChecks.contains) {
  if ($paths -notcontains $entry) { throw ('Required archive entry missing: ' + $entry) }
}
foreach ($entry in $lock.archiveChecks.doesNotContain) {
  if ($paths -contains $entry) { throw ('Unexpected archive entry present: ' + $entry) }
}
Write-Host ('ARCHIVE_VERIFIED: asset SHA-256 + archive inventory only; ' + $paths.Count + ' entries. Component contents/hashes are NOT verified.')
Write-Host 'This verifies bytes and archive inventory only; it does not install or run the package.'
