$p = 'HKCU:\Control Panel\International\User Profile\zh-Hans-CN'
$v = Get-ItemProperty $p
$v.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' } | ForEach-Object { $n = $_.Name; $val = $v.$n; Write-Output ($n + ' = ' + $val) }
