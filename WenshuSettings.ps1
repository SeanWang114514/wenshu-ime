$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$reg = Get-ItemProperty -Path 'HKCU:\Software\Wenshu\IME'
if ($reg -and $reg.RimeUserDir) { $rime = $reg.RimeUserDir } else { $rime = Join-Path $env:APPDATA 'Wenshu' }
$install = if (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'WenshuServer.exe')) {
  $PSScriptRoot
} elseif (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'bin\WenshuServer.exe')) {
  Split-Path -Parent $PSScriptRoot
} else {
  Join-Path $env:ProgramFiles 'Wenshu'
}
$binDir = if (Test-Path -LiteralPath (Join-Path $install 'bin\WenshuServer.exe')) { Join-Path $install 'bin' } else { $install }
$custom = Join-Path $rime 'weasel.custom.yaml'
$schema  = Join-Path $rime 'rime_ice.custom.yaml'
$debug   = Join-Path $rime 'nova-debug.txt'

function Backup-File([string]$path) {
  if (Test-Path $path) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item -LiteralPath $path -Destination ($path + '.bak-wenshu-settings-' + $stamp) -Force
  }
}

function Get-YamlValue([string]$path, [string]$key) {
  if (-not (Test-Path $path)) { return '' }
  $pat = '^\s*"' + [regex]::Escape($key) + '"\s*:\s*(.*)$'
  $line = Get-Content -LiteralPath $path | Where-Object { $_ -match $pat } | Select-Object -First 1
  if ($line) { return ($line -replace $pat, '$1') }
  return ''
}

function Set-YamlValue([string]$path, [string]$key, [string]$value) {
  if (-not (Test-Path $path)) { return }
  Backup-File $path
  $pat = '^(\s*"' + [regex]::Escape($key) + '"\s*:\s*)(.*)$'
  $text = Get-Content -LiteralPath $path
  $text = $text | ForEach-Object {
    if ($_ -match $pat) { $matches[1] + $value } else { $_ }
  }
  Set-Content -LiteralPath $path -Value $text -Encoding UTF8
}

function Get-NovaFilter {
  if (-not (Test-Path $schema)) { return $false }
  $lines = Get-Content -LiteralPath $schema
  return [bool]($lines | Where-Object { $_ -match '^\s*-\s*nova_lm_filter\s*(#.*)?$' })
}

function Set-NovaFilter([bool]$on) {
  if (-not (Test-Path $schema)) { return }
  Backup-File $schema
  $text = Get-Content -LiteralPath $schema
  $text = $text | ForEach-Object {
    if ($_ -match '^(\s*)#\s*-\s*nova_lm_filter\s*(#.*)?$') {
      if ($on) { $matches[1] + '- nova_lm_filter  # GPT-2 整句重排（文枢设置）' } else { $_ }
    } elseif ($_ -match '^(\s*)-\s*nova_lm_filter\s*(#.*)?$') {
      if ($on) { $_ } else { $matches[1] + '# - nova_lm_filter  # GPT-2 重排已关闭（文枢设置）' }
    } else { $_ }
  }
  Set-Content -LiteralPath $schema -Value $text -Encoding UTF8
}

function Get-Badge {
  if (-not (Test-Path $debug)) { return $false }
  $line = Get-Content -LiteralPath $debug | Where-Object { $_ -match '^\s*badge\s*=\s*1\s*$' } | Select-Object -First 1
  return [bool]$line
}

function Set-Badge([bool]$on) {
  Backup-File $debug
  $v = if ($on) { '1' } else { '0' }
  if (Test-Path $debug) {
    $text = Get-Content -LiteralPath $debug
    $found = $false
    $text = $text | ForEach-Object {
      if ($_ -match '^\s*badge\s*=') { $found = $true; 'badge=' + $v } else { $_ }
    }
    if (-not $found) { $text += 'badge=' + $v }
    Set-Content -LiteralPath $debug -Value $text -Encoding UTF8
  } else {
    Set-Content -LiteralPath $debug -Value ('badge=' + $v + [Environment]::NewLine + 'log=1') -Encoding UTF8
  }
}

function Status-Text {
  $srv = Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue
  $s = if ($srv) { '服务: 运行中 (PID ' + $srv.Id + ')' } else { '服务: 未运行' }
  $imeKey = 'HKCU:\Control Panel\International\User Profile\zh-Hans-CN'
  $w = '0804:{5FF6AD10-5FCD-4B90-9B5F-F4FF59DCB59E}{F57D0ADD-4DEC-4AAA-8566-B9ED0DADDE14}'
  $p = Get-ItemProperty $imeKey
  if ($p -and $p.$w -eq 1) { $s += ' | 默认输入法: 文枢' } else { $s += ' | 默认输入法: 非文枢' }
  $model = Join-Path $install 'data\nova_lm\gpt2.gguf'
  if (-not (Test-Path -LiteralPath $model)) { $model = Join-Path $install 'shared\nova_lm\gpt2.gguf' }
  if (-not (Test-Path -LiteralPath $model)) { $model = Join-Path $rime 'nova_lm\gpt2.gguf' }
  if (Test-Path $model) { $s += ' | GPT-2 模型: 已就绪' } else { $s += ' | GPT-2 模型: 缺失' }
  return $s
}

$form = New-Object System.Windows.Forms.Form
$form.Text = '文枢输入法设置 / Wenshu Settings'
$form.Width = 480
$form.Height = 520
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false

$y = 16
function Add-Label([string]$text, [int]$top) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Left = 20; $l.Top = $top; $l.Width = 420; $l.AutoSize = $true
  $form.Controls.Add($l); return $l
}

Add-Label '文枢输入法 · 自己的设置面板（内置 Rime 引擎）' $y
$y += 28
Add-Label '外观 / Appearance' $y
$y += 24

$cmbTheme = New-Object System.Windows.Forms.ComboBox
$cmbTheme.Left = 20; $cmbTheme.Top = $y; $cmbTheme.Width = 420; $cmbTheme.DropDownStyle = 'DropDownList'
[void]$cmbTheme.Items.Add('文枢·墨白（白底黑字）')
[void]$cmbTheme.Items.Add('文枢·墨夜（黑底白字）')
$cur = Get-YamlValue $custom 'style/color_scheme'
if ($cur -eq 'wenshu_ink_dark') { $cmbTheme.SelectedIndex = 1 }
else { $cmbTheme.SelectedIndex = 0 }
$form.Controls.Add($cmbTheme)
$y += 34

Add-Label '候选字号 / Font size' $y
$numFont = New-Object System.Windows.Forms.NumericUpDown
$numFont.Left = 180; $numFont.Top = $y - 2; $numFont.Width = 80
$numFont.Minimum = 12; $numFont.Maximum = 24; $numFont.Value = 15
$fv = Get-YamlValue $custom 'style/font_point'
if ($fv -match '^\d+$') { $numFont.Value = [int]$fv }
$form.Controls.Add($numFont)
$y += 34

Add-Label '候选框最大宽度 / Max width' $y
$numWidth = New-Object System.Windows.Forms.NumericUpDown
$numWidth.Left = 180; $numWidth.Top = $y - 2; $numWidth.Width = 90
$numWidth.Minimum = 600; $numWidth.Maximum = 1800; $numWidth.Value = 1100
$wv = Get-YamlValue $custom 'style/layout/max_width'
if ($wv -match '^\d+$') { $numWidth.Value = [int]$wv }
$form.Controls.Add($numWidth)
$y += 40

Add-Label '智能 / Smart' $y
$y += 24
$chkGpt = New-Object System.Windows.Forms.CheckBox
$chkGpt.Text = '启用 GPT-2 整句重排（nova_lm_filter）'
$chkGpt.Left = 20; $chkGpt.Top = $y; $chkGpt.Width = 420
$chkGpt.Checked = [bool]((Get-Content -LiteralPath $schema -ErrorAction SilentlyContinue) -match '^\s*-\s*nova_lm_filter\s*(#.*)?$')
$form.Controls.Add($chkGpt)
$y += 30
$chkBadge = New-Object System.Windows.Forms.CheckBox
$chkBadge.Text = '在 GPT-2 改写过的候选后显示 nova 标记'
$chkBadge.Left = 20; $chkBadge.Top = $y; $chkBadge.Width = 420
$chkBadge.Checked = [bool]((Get-Content -LiteralPath $debug -ErrorAction SilentlyContinue) -match '^\s*badge\s*=\s*1\s*$')
$form.Controls.Add($chkBadge)
$y += 42

function Add-Button([string]$text, [int]$left, [int]$top, [int]$width, [scriptblock]$onClick) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Left = $left; $b.Top = $top; $b.Width = $width; $b.Height = 32
  $b.Add_Click($onClick)
  $form.Controls.Add($b); return $b
}

Add-Button '应用并部署' 20 $y 140 {
  try {
    $scheme = switch ($cmbTheme.SelectedIndex) { 0 {'wenshu_ink'} 1 {'wenshu_ink_dark'} default {'wenshu_ink'} }
    Set-YamlValue $custom 'style/color_scheme' $scheme
    Set-YamlValue $custom 'style/font_point' ([string]$numFont.Value)
    Set-YamlValue $custom 'style/layout/max_width' ([string]$numWidth.Value)
    Set-NovaFilter $chkGpt.Checked
    Set-Badge $chkBadge.Checked
    if (Test-Path (Join-Path $binDir 'WenshuDeployer.exe')) {
      Start-Process -FilePath (Join-Path $binDir 'WenshuDeployer.exe') -ArgumentList '/deploy' -WorkingDirectory $install
    }
    [System.Windows.Forms.MessageBox]::Show('设置已写入，并开始部署。几秒后候选项即可生效。', '文枢设置', 'OK', 'Information')
  } catch {
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '写入失败', 'OK', 'Error')
  }
}
Add-Button '重启服务' 172 $y 140 {
  Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue | Stop-Process -Force
  if (Test-Path (Join-Path $binDir 'WenshuServer.exe')) {
    Start-Process -FilePath (Join-Path $binDir 'WenshuServer.exe') -WorkingDirectory $install
  }
}
Add-Button '修复输入法' 324 $y 116 {
  $fix = Join-Path $PSScriptRoot 'repair-wenshu.ps1'
  if (Test-Path $fix) { Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $fix + '"') }
}
$y += 42
Add-Button '打开 v 菜单设置' 20 $y 140 {
  $b = Join-Path $PSScriptRoot '打开设置.bat'
  if (Test-Path $b) { Start-Process $b }
}
Add-Button '高级设置（原方案选单）' 172 $y 180 {
  if (Test-Path (Join-Path $binDir 'WenshuDeployer.exe')) {
    Start-Process -FilePath (Join-Path $binDir 'WenshuDeployer.exe') -WorkingDirectory $install
  }
}
Add-Button '关闭' 364 $y 76 { $form.Close() }
$y += 44

$status = Add-Label (Status-Text) $y
$status.Height = 60
$btnRefresh = Add-Button '刷新状态' 20 ($y + 52) 100 { $status.Text = Status-Text }

$form.ShowDialog() | Out-Null
