# 安装-收尾.ps1 —— 源码目录安装包的收尾步骤（独立文枢运行时）
# 只操作文枢自己的用户目录、注册表与进程，不依赖、不调用、不修改小狼毫。
# 本文件保持 UTF-8 带 BOM（Windows PowerShell 5.1 需要）。

$ErrorActionPreference = 'Continue'
$RimeDir = $PSScriptRoot
if (-not $RimeDir) { $RimeDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

Write-Host '=== Wenshu IME post-install (standalone) ==='
Write-Host "User dir : $RimeDir"

if ($env:RIME_INSTALL_SKIP_POST) {
    Write-Host 'RIME_INSTALL_SKIP_POST is set - steps skipped (copy-only test).'
    exit 0
}

# ---------------------------------------------------------------- 1. locate Wenshu runtime
$install = Join-Path $env:ProgramFiles 'Wenshu'
if (-not (Test-Path -LiteralPath (Join-Path $install 'WenshuDeployer.exe'))) {
    $proc = Get-Process WenshuServer -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.Path) { $install = Split-Path -Parent $proc.Path }
}
if (-not (Test-Path -LiteralPath (Join-Path $install 'WenshuDeployer.exe'))) {
    Write-Host '未找到文枢运行时（WenshuDeployer.exe）。请先运行 WenshuIME-Setup 安装包；本流程不再需要或安装小狼毫。'
    exit 1
}
Write-Host "Wenshu   : $install"

# ------------------------------------------------------------- 2. point Wenshu at copied profile
try {
    $imeKey = 'HKCU:\Software\Wenshu\IME'
    if (-not (Test-Path $imeKey)) { New-Item -Path $imeKey -Force | Out-Null }
    New-ItemProperty -Path $imeKey -Name 'RimeUserDir' -Value $RimeDir -PropertyType String -Force | Out-Null
    Write-Host "Registry : HKCU\Software\Wenshu\IME\RimeUserDir = $RimeDir"
} catch {
    Write-Host "Registry FAILED: $($_.Exception.Message)"
}

# --------------------------------------------------------------- 3. deploy with WenshuDeployer
try {
    Get-Process WenshuServer,WenshuDeployer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 800
    $p = Start-Process -FilePath (Join-Path $install 'WenshuDeployer.exe') -ArgumentList '/deploy' -WorkingDirectory $install -Wait -PassThru
    if ($p -and $p.ExitCode -eq 0) {
        Write-Host 'Deploy   : succeeded (exit 0)'
    } else {
        $code = if ($p) { $p.ExitCode } else { 'unknown' }
        Write-Host ("Deploy   : FAILED exit=" + $code)
    }
} catch {
    Write-Host "Deploy FAILED: $($_.Exception.Message)"
}

# --------------------------------------------------- 4. register Wenshu autostart entries
try {
    $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (-not (Test-Path $run)) { New-Item -Path $run -Force | Out-Null }
    $settings = Join-Path $install 'VMenuSettings.exe'
    $entries = [ordered]@{
        WenshuServer       = '"' + (Join-Path $install 'WenshuServer.exe') + '"'
        WenshuVMenuWatcher = '"' + $settings + '" --rime "' + $RimeDir + '" --mutex WenshuVMenuSettingsGui'
        WenshuTrayIcon     = '"' + (Join-Path $install 'wenshu-tray.exe') + '"'
    }
    foreach ($k in $entries.Keys) {
        New-ItemProperty -Path $run -Name $k -Value $entries[$k] -PropertyType String -Force | Out-Null
    }
    Remove-ItemProperty -Path $run -Name 'RimeVMenuWatcher' -ErrorAction SilentlyContinue
    Write-Host 'Autostart: WenshuServer / WenshuVMenuWatcher / WenshuTrayIcon registered'
} catch {
    Write-Host "Autostart FAILED: $($_.Exception.Message)"
}

# --------------------------------------------------- 5. start Wenshu service and tray
try {
    Get-Process WenshuServer -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Seconds 1
    Start-Process -FilePath (Join-Path $install 'WenshuServer.exe') -WorkingDirectory $install
    if (Test-Path -LiteralPath (Join-Path $install 'wenshu-tray.exe')) {
        Start-Process -FilePath (Join-Path $install 'wenshu-tray.exe') -WorkingDirectory $install
    }
    if (Get-Process WenshuServer -ErrorAction SilentlyContinue) {
        Write-Host 'WenshuServer: started.'
    } else {
        Write-Host 'WenshuServer: FAILED to start.'
    }
} catch {
    Write-Host "WenshuServer start FAILED: $($_.Exception.Message)"
}

Write-Host ''
Write-Host '=== All done ==='
Write-Host 'Typing tips: press v to open the feature menu, v then 1 for the settings window.'
exit 0
