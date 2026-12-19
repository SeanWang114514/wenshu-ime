<#
Repair Wenshu IME: make sure the server is running and Wenshu is the default zh-Hans IME.
Safe to run repeatedly. No admin rights required for HKCU changes.
#>
$ErrorActionPreference = 'SilentlyContinue'

$install = 'C:\Program Files\Wenshu'
if (-not (Test-Path (Join-Path $install 'WenshuServer.exe'))) {
  Write-Error 'WenshuServer.exe not found. Install Wenshu first.'
  exit 1
}

# 1. Start the server if it is not running.
$srv = Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue
if (-not $srv) {
  Start-Process -FilePath (Join-Path $install 'WenshuServer.exe') -WorkingDirectory $install
  Start-Sleep -Seconds 2
  Write-Output 'WenshuServer started.'
} else {
  Write-Output ('WenshuServer already running (PID ' + $srv.Id + ').')
}

# 2. Put Wenshu first in the zh-Hans IME order.
$imeKey = 'HKCU:\Control Panel\International\User Profile\zh-Hans-CN'
$wenshu = '0804:{5FF6AD10-5FCD-4B90-9B5F-F4FF59DCB59E}{F57D0ADD-4DEC-4AAA-8566-B9ED0DADDE14}'
$weasel = '0804:{A3F4CDED-B1E9-41EE-9CA6-7B4D0DE6CB0A}{3D02CAB6-2B8E-4781-BA20-1C9267529467}'
if (Test-Path $imeKey) {
  $props = Get-ItemProperty $imeKey
  $names = $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $_.Name }
  if ($names -contains $wenshu) {
    Set-ItemProperty -Path $imeKey -Name $wenshu -Value 1 -Type DWord
    if ($names -contains $weasel) { Set-ItemProperty -Path $imeKey -Name $weasel -Value 2 -Type DWord }
    $others = $names | Where-Object { $_ -ne $wenshu -and $_ -ne $weasel -and $_ -ne 'CachedLanguageName' }
    $n = 3
    foreach ($o in $others) { Set-ItemProperty -Path $imeKey -Name $o -Value $n -Type DWord; $n++ }
    Write-Output 'Wenshu set as the first zh-Hans IME.'
  } else {
    Write-Warning 'Wenshu IME entry not found in the language profile; run WenshuSetup /register as admin.'
  }
} else {
  Write-Warning 'zh-Hans-CN language profile not found.'
}

# 3. Re-run deployment. A running server is not proof that deployment succeeded.
$deployer = Join-Path $install 'WenshuDeployer.exe'
$marker = Join-Path $env:APPDATA 'Wenshu\deploy-failed.txt'
if (Test-Path $deployer) {
  Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 1
  $p = Start-Process -FilePath $deployer -ArgumentList '/deploy' -WorkingDirectory $install -Wait -PassThru
  if ($p -and $p.ExitCode -eq 0) {
    if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force; Write-Output 'Deploy succeeded; cleared stale deploy-failed.txt marker.' }
    Write-Output 'Deploy succeeded (exit 0).'
  } else {
    $code = if ($p) { $p.ExitCode } else { 'unknown' }
    $msg = 'WenshuDeployer /deploy failed at ' + (Get-Date -Format o) + ' exit=' + $code
    New-Item -ItemType Directory -Force -Path (Split-Path $marker) | Out-Null
    Set-Content -LiteralPath $marker -Value $msg -Encoding UTF8
    Write-Output ('FAIL: ' + $msg)
  }
  Start-Process -FilePath (Join-Path $install 'WenshuServer.exe') -WorkingDirectory $install
  Start-Sleep -Seconds 2
} else {
  Write-Output 'FAIL: WenshuDeployer.exe not found; deployment not re-run.'
}

# 4. Report status. Do not clear the failure marker based only on process presence.
$srv = Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue
if ($srv) {
  if (Test-Path -LiteralPath $marker) {
    Write-Output ('WARNING: WenshuServer PID ' + $srv.Id + ' is running, but deploy-failed.txt is still present.')
  } else {
    Write-Output ('OK: WenshuServer PID ' + $srv.Id)
  }
} else { Write-Output 'FAIL: WenshuServer is not running.' }
