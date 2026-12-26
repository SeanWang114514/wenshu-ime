param([ValidateSet('Status','Open','EnableOrb')][string]$Action='Open',[switch]$EnableOrb,[switch]$NoOpen)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
if($EnableOrb){$Action='EnableOrb'}
function Find-SayItExe {
  foreach($base in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')){
    foreach($key in @(Get-ChildItem $base -ErrorAction SilentlyContinue)){
      $p=Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue
      if($p.DisplayName -notmatch 'SayIt|说吧'){continue}
      foreach($value in @($p.DisplayIcon, $(if($p.InstallLocation){Join-Path $p.InstallLocation.Trim().Trim([char]34) 'SayIt.exe'}))){
        if(-not $value){continue}; $candidate=$value.Trim()
        if($candidate -match '^"([^"]+)"'){$candidate=$Matches[1]}else{$candidate=$candidate -replace ',\s*-?\d+\s*$',''}
        if($candidate -match '(?i)SayIt[.]exe$' -and (Test-Path -LiteralPath $candidate -PathType Leaf)){return $candidate}
      }
    }
  }
  foreach($c in @((Join-Path $env:LOCALAPPDATA 'Programs\SayIt\SayIt.exe'),(Join-Path $env:ProgramFiles 'SayIt\SayIt.exe'))){if(Test-Path -LiteralPath $c){return $c}}
  return ''
}
function Get-StatePath {
  $root=Join-Path $env:LOCALAPPDATA 'com.henjicc.sayit'; $pointer=Join-Path $root 'data-root.json'
  if(Test-Path -LiteralPath $pointer){
    $p=Get-Content -LiteralPath $pointer -Raw -Encoding UTF8 | ConvertFrom-Json
    if($p.root -and [IO.Path]::IsPathRooted($p.root) -and (Test-Path -LiteralPath $p.root -PathType Container)){$root=$p.root}
  }
  return (Join-Path $root 'say-it-state.json')
}
$exe=Find-SayItExe; $statePath=Get-StatePath; $state=$null
if($Action -ne 'Open' -and (Test-Path -LiteralPath $statePath)){$state=Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json}
$running=@(Get-Process -Name SayIt -ErrorAction SilentlyContinue)
if($Action -eq 'Status') {
  if(-not $exe){Write-Output 'SayIt：未安装'}else{Write-Output 'SayIt：已安装'}
  if($running.Count){Write-Output '运行状态：运行中'}else{Write-Output '运行状态：未运行'}
  if($null -eq $state){Write-Output '配置：尚未完成首次运行'}else{
    if($state.floating_orb.enabled){Write-Output '悬浮球：已启用'}else{Write-Output '悬浮球：未启用'}
    $model=[string]$state.app_settings.dictationPrefs.asrModel; if(-not $model){$model='未选择'}
    Write-Output ('识别模型：'+$model)
  }; exit 0
}
if(-not $exe){throw '未找到 SayIt，请在文枢安装向导中勾选 SayIt。'}
if($Action -eq 'EnableOrb') {
  # Do not terminate an active dictation session or rewrite its live state.
  if($null -eq $state){throw '首次运行后请在 SayIt 设置中启用悬浮球。'}
  elseif(-not $state.floating_orb.enabled) {
    if($running.Count){throw 'SayIt 正在运行，请结束录音并从其托盘菜单启用悬浮球；未修改运行中的配置。'}
    if($null -eq $state.floating_orb){$state|Add-Member -NotePropertyName floating_orb -NotePropertyValue ([pscustomobject]@{enabled=$true})}else{$state.floating_orb|Add-Member -NotePropertyName enabled -NotePropertyValue $true -Force}
    $dir=Split-Path $statePath; $temp=Join-Path $dir ([IO.Path]::GetRandomFileName()); $backup=$statePath+'.wenshu-backup-'+(Get-Date -Format 'yyyyMMddHHmmssfff')
    try{[IO.File]::WriteAllText($temp,($state|ConvertTo-Json -Depth 100),(New-Object Text.UTF8Encoding($false))); [void]((Get-Content $temp -Raw -Encoding UTF8)|ConvertFrom-Json); [IO.File]::Replace($temp,$statePath,$backup)}finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force}}
    Write-Output '悬浮球：已启用（原配置已备份）'
  }
}
if(-not $NoOpen){Start-Process -FilePath $exe; Write-Output '已请求打开 SayIt 主窗口'}
