param(
  [string]$EvidenceRoot = 'D:\VibeCoding\微信输入法逆向\output\vmenu-cancel-20270102',
  [switch]$Elevated
)

$ErrorActionPreference = 'Stop'
$planPath = Join-Path $EvidenceRoot 'deployment-plan.json'
$resultPath = Join-Path $EvidenceRoot 'deployment-result.json'
$plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json
$server = 'C:\Program Files\Wenshu\WenshuServer.exe'

function Get-Hash([string]$Path) {
  return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Replace-HostFile([string]$Source, [string]$Target) {
  $retired = $Target + '.before-vmenu-' + (Get-Date -Format yyyyMMddHHmmss) + '-' + [guid]::NewGuid().ToString('N')
  try {
    [IO.File]::Replace($Source, $Target, [NullString]::Value)
  } catch [IO.IOException] {
    [IO.File]::Move($Target, $retired)
    try {
      [IO.File]::Move($Source, $Target)
    } catch {
      [IO.File]::Move($retired, $Target)
      throw
    }
  }
}

if (!$Elevated) {
  $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'), '-Elevated', '-EvidenceRoot', ('"' + $EvidenceRoot + '"'))
  $helper = Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -Verb RunAs -WindowStyle Hidden -ArgumentList $arguments -Wait -PassThru
  if ($helper.ExitCode -ne 0) {
    throw ('Elevated deployment failed; see ' + $resultPath)
  }
  $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
  if ($result.Status -ne 'files-deployed') {
    throw ('Unexpected elevated result: ' + $result.Status)
  }
  $running = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue)
  if ($running.Count -eq 0) {
    Start-Process -FilePath $server -WindowStyle Hidden
  }
  Start-Sleep -Seconds 2
  $running = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Where-Object Path -eq $server)
  if ($running.Count -ne 1) {
    throw ('Unexpected server count after deployment: ' + $running.Count)
  }
  $result.Status = 'deployed'
  $result | Add-Member -NotePropertyName NewPid -NotePropertyValue $running[0].Id -Force
  $result | Add-Member -NotePropertyName NewStart -NotePropertyValue $running[0].StartTime.ToString('o') -Force
  $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8
  $result | ConvertTo-Json -Depth 8
  exit 0
}

if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw 'Administrator token required.'
}

$result = [ordered]@{
  Date = (Get-Date).ToString('o')
  Status = 'preparing'
  Backup = $plan.Backup
  Files = @()
  ProtectedUnchanged = $false
  OldPids = @()
  Error = $null
  RollbackErrors = @()
}
$staged = @()
$replaced = @()
$stopped = $false

try {
  foreach ($entry in $plan.Files) {
    if ((Get-Hash $entry.Source) -ne $entry.NewHash -or (Get-Hash $entry.Backup) -ne $entry.OldHash) {
      throw ('Source or backup changed: ' + $entry.Name)
    }
    if ((Get-Hash $entry.Target) -ne $entry.OldHash) {
      throw ('Concurrent installation change: ' + $entry.Name)
    }
    $temporary = $entry.Target + '.new-vmenu-' + [guid]::NewGuid().ToString('N')
    Copy-Item -LiteralPath $entry.Source -Destination $temporary
    if ((Get-Hash $temporary) -ne $entry.NewHash) {
      throw ('Staging hash mismatch: ' + $entry.Name)
    }
    $staged += [pscustomobject]@{ Entry = $entry; Temporary = $temporary }
  }
  foreach ($entry in $plan.Protected) {
    if ((Get-Hash $entry.Path) -ne $entry.Hash) {
      throw ('Protected file changed before deployment: ' + $entry.Path)
    }
  }
  $running = @(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue | Where-Object Path -eq $server)
  $result.OldPids = @($running.Id)
  foreach ($process in $running) {
    Stop-Process -Id $process.Id
    $process.WaitForExit(5000) | Out-Null
    if (!$process.HasExited) {
      throw ('Server did not exit: ' + $process.Id)
    }
  }
  $stopped = $true
  foreach ($item in $staged) {
    if ((Get-Hash $item.Entry.Target) -ne $item.Entry.OldHash) {
      throw ('Concurrent file change: ' + $item.Entry.Name)
    }
    Replace-HostFile $item.Temporary $item.Entry.Target
    $replaced += $item.Entry
    if ((Get-Hash $item.Entry.Target) -ne $item.Entry.NewHash) {
      throw ('Installed hash mismatch: ' + $item.Entry.Name)
    }
    $result.Files += @{ Name = $item.Entry.Name; Hash = (Get-Hash $item.Entry.Target) }
  }
  foreach ($entry in $plan.Protected) {
    if ((Get-Hash $entry.Path) -ne $entry.Hash) {
      throw ('Protected file changed: ' + $entry.Path)
    }
  }
  $result.ProtectedUnchanged = $true
  $result.Status = 'files-deployed'
} catch {
  $result.Status = 'failed'
  $result.Error = $_.Exception.Message
  foreach ($entry in $replaced) {
    try {
      $temporary = $entry.Target + '.rollback-vmenu-' + [guid]::NewGuid().ToString('N')
      Copy-Item -LiteralPath $entry.Backup -Destination $temporary
      Replace-HostFile $temporary $entry.Target
      if ((Get-Hash $entry.Target) -ne $entry.OldHash) {
        throw ('Rollback hash mismatch: ' + $entry.Name)
      }
    } catch {
      $result.RollbackErrors += $_.Exception.Message
    }
  }
  if ($stopped -and !(Get-Process -Name WenshuServer -ErrorAction SilentlyContinue)) {
    Start-Process -FilePath $server -WindowStyle Hidden
  }
  $result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8
  exit 1
}

$result | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $resultPath -Encoding utf8
