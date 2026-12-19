$ErrorActionPreference = 'Stop'
$src = 'D:\VibeCoding\wenshu-ime\dev\icons\wenshu-v2'
$ud  = 'C:\Users\SeanWang\AppData\Roaming\Wenshu'
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

# 1) backup + copy icons
foreach ($n in @('zh.ico','en.ico','brand.ico')) {
  $dst = Join-Path $ud $n
  if (Test-Path -LiteralPath $dst) { Copy-Item -LiteralPath $dst -Destination ($dst + '.bak-' + $stamp) -Force }
  Copy-Item -LiteralPath (Join-Path $src $n) -Destination $dst -Force
}

# 2) patch schema custom yaml
$custom = Join-Path $ud 'rime_ice.custom.yaml'
$text = Get-Content -LiteralPath $custom -Raw
if ($text -notmatch 'schema/brand_icon:') {
  Copy-Item -LiteralPath $custom -Destination ($custom + '.bak-' + $stamp) -Force
  $text = $text -replace '(?m)^(\s*# \d+\)\s+)(.*)$', '$1$2'
  $text = $text -replace '(?m)^(\s*schema/ascii_icon: en\.ico\s*)$', ('$1' + [Environment]::NewLine + '  schema/brand_icon: brand.ico')
  Set-Content -LiteralPath $custom -Value $text -Encoding UTF8
}

# 3) patch generated schema
$gen = Join-Path $ud 'build\rime_ice.schema.yaml'
$text = Get-Content -LiteralPath $gen -Raw
if ($text -notmatch '(?m)^\s*brand_icon:') {
  Copy-Item -LiteralPath $gen -Destination ($gen + '.bak-' + $stamp) -Force
  $text = $text -replace '(?m)^(\s*zhung_icon: zh\.ico\s*)$', ('$1' + [Environment]::NewLine + '  brand_icon: brand.ico')
  Set-Content -LiteralPath $gen -Value $text -Encoding UTF8
}

# 4) enable independent tray icon in both weasel.yaml copies
foreach ($rel in @('weasel.yaml','build\weasel.yaml')) {
  $f = Join-Path $ud $rel
  $text = Get-Content -LiteralPath $f -Raw
  if ($text -match 'display_tray_icon:\s*false') {
    Copy-Item -LiteralPath $f -Destination ($f + '.bak-' + $stamp) -Force
    $text = $text -replace 'display_tray_icon:\s*false', 'display_tray_icon: true'
    Set-Content -LiteralPath $f -Value $text -Encoding UTF8
  }
}

# 5) restart server cleanly
$exe = 'C:\Program Files\Wenshu\WenshuServer.exe'
& $exe /q | Out-Null
Start-Sleep -Milliseconds 700
Start-Process -FilePath $exe -WindowStyle Hidden
Start-Sleep -Milliseconds 800
& $exe /nascii | Out-Null
Start-Sleep -Milliseconds 500
Get-Process -Name 'WenshuServer' -ErrorAction SilentlyContinue | Select-Object Id,ProcessName,Path | Format-Table -AutoSize
Write-Output ('ICON_CONFIG_APPLIED ' + $stamp)
