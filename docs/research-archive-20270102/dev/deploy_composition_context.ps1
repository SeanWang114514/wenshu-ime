param(
  [string]$EvidenceRoot = 'D:\VibeCoding\微信输入法逆向\output\gpt2-context-deploy-20270101'
)

$ErrorActionPreference = 'Stop'
$SourceRoot = 'D:\VibeCoding\wenshu-ime\rime-sandbox\lua'
$UserRoot = Join-Path $env:APPDATA 'Wenshu'
$LiveRoot = Join-Path $UserRoot 'lua'
$Server = 'C:\Program Files\Wenshu\WenshuServer.exe'
$Validated = Get-Content -LiteralPath 'D:\VibeCoding\微信输入法逆向\output\gpt2-context-20261231\selection-final-v2.json' -Raw -Encoding utf8 | ConvertFrom-Json
$Names = @('composition_context.lua', 'nova_context.lua', 'nova_bridge.lua', 'prediction_filter.lua')
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$BackupRoot = Join-Path (Join-Path $UserRoot 'backup') ('composition-context-' + $Stamp)

if (-not (Test-Path -LiteralPath $Server -PathType Leaf)) { throw 'Installed Wenshu server is missing' }
if (-not (Test-Path -LiteralPath $LiveRoot -PathType Container)) { throw 'Installed Wenshu Lua directory is missing' }
foreach ($Name in $Names) {
  $Hash = (Get-FileHash -LiteralPath (Join-Path $SourceRoot $Name) -Algorithm SHA256).Hash
  if ($Hash -ne $Validated.lua_hashes.$Name) { throw ('Source differs from validated replay: ' + $Name) }
}

New-Item -ItemType Directory -Path $BackupRoot -ErrorAction Stop | Out-Null
New-Item -ItemType Directory -Path $EvidenceRoot -Force | Out-Null
$Before = foreach ($Name in $Names) {
  $LivePath = Join-Path $LiveRoot $Name
  $Exists = Test-Path -LiteralPath $LivePath -PathType Leaf
  if ($Exists) { Copy-Item -LiteralPath $LivePath -Destination (Join-Path $BackupRoot $Name) }
  [pscustomobject]@{name=$Name; existed=$Exists; sha256=$(if ($Exists) {(Get-FileHash -LiteralPath $LivePath).Hash} else {$null})}
}
$GuardPaths = @(
  (Join-Path $UserRoot 'rime_ice.custom.yaml'),
  (Join-Path $UserRoot 'build\rime_ice.schema.yaml'),
  (Join-Path $UserRoot 'nova_lm\gpt2.gguf'),
  (Join-Path $UserRoot 'nova_lm\charmap.tsv'),
  'C:\Program Files\Wenshu\rime.dll'
)
$GuardsBefore = @($GuardPaths | ForEach-Object { Get-FileHash -LiteralPath $_ | Select-Object Path,Hash })
$ProcessesBefore = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Select-Object Id,StartTime)
$Manifest = [ordered]@{
  timestamp=(Get-Date -Format o); backup=$BackupRoot; source=$SourceRoot; destination=$LiveRoot
  before=@($Before); guards_before=$GuardsBefore; processes_before=$ProcessesBefore
}
$Manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $BackupRoot 'manifest.json') -Encoding utf8

foreach ($Name in $Names) {
  Copy-Item -LiteralPath (Join-Path $SourceRoot $Name) -Destination (Join-Path $LiveRoot $Name) -Force
}
$After = foreach ($Name in $Names) {
  $Hash = (Get-FileHash -LiteralPath (Join-Path $LiveRoot $Name)).Hash
  if ($Hash -ne $Validated.lua_hashes.$Name) { throw ('Deployed hash mismatch: ' + $Name) }
  [pscustomobject]@{name=$Name; sha256=$Hash}
}
$GuardsAfter = @($GuardPaths | ForEach-Object { Get-FileHash -LiteralPath $_ | Select-Object Path,Hash })
for ($Index=0; $Index -lt $GuardsBefore.Count; $Index++) {
  if ($GuardsBefore[$Index].Hash -ne $GuardsAfter[$Index].Hash) { throw ('Protected file changed: ' + $GuardsBefore[$Index].Path) }
}
$Manifest.after=@($After)
$Manifest.guards_after=$GuardsAfter
$Manifest.files_verified=$true
$Manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $EvidenceRoot 'deployment.json') -Encoding utf8
$Restart = Start-Process -FilePath $Server -WorkingDirectory (Split-Path $Server) -WindowStyle Hidden -PassThru
$Manifest.restart_request_pid=$Restart.Id
$Manifest | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $EvidenceRoot 'deployment.json') -Encoding utf8
Write-Output ('BACKUP=' + $BackupRoot)
Write-Output ('RESTART_REQUEST_PID=' + $Restart.Id)
Write-Output 'FILES_VERIFIED=4/4; SCHEMA_AND_MODELS_UNCHANGED=5/5'
