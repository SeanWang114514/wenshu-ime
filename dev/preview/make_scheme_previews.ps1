# -*- coding: utf-8 -*-
# 文枢输入法 · 自带配色预览图生成器（自己绘制，不使用小狼毫自带预览图）
# 输出 200x232 PNG：color_scheme_wenshu_ink.png / color_scheme_wenshu_ink_dark.png
param([string]$OutDir = $PSScriptRoot)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$W = 200; $H = 232; $S = 4
$fontName = 'Microsoft YaHei UI'
$fonts = @('Microsoft YaHei UI','Microsoft YaHei','Segoe UI')
$installed = (New-Object System.Drawing.Text.InstalledFontCollection).Families | ForEach-Object { $_.Name }
foreach ($f in $fonts) { if ($installed -contains $f) { $fontName = $f; break } }

function C([string]$hex) {
  if ($hex.Length -eq 8) { return [System.Drawing.Color]::FromArgb([Convert]::ToInt32($hex.Substring(0,2),16),[Convert]::ToInt32($hex.Substring(2,2),16),[Convert]::ToInt32($hex.Substring(4,2),16),[Convert]::ToInt32($hex.Substring(6,2),16)) }
  return [System.Drawing.Color]::FromArgb([Convert]::ToInt32($hex.Substring(0,2),16),[Convert]::ToInt32($hex.Substring(2,2),16),[Convert]::ToInt32($hex.Substring(4,2),16))
}
function RoundPath([single]$x,[single]$y,[single]$w,[single]$h,[single]$r) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = $r * 2
  $p.AddArc($x, $y, $d, $d, 180, 90)
  $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
  $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
  $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
  $p.CloseFigure()
  return $p
}

function Draw-Preview([string]$file, [hashtable]$t) {
  $bmp = New-Object System.Drawing.Bitmap ($W * $S), ($H * $S)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
  $g.Clear([System.Drawing.Color]::White)
  $g.ScaleTransform($S, $S)

  function BrushOf([string]$hex) { return New-Object System.Drawing.SolidBrush (C $hex) }

  # 阴影（多层柔和）
  $sh = [System.Drawing.Color]::FromArgb(18, 0, 0, 0)
  foreach ($i in 1..3) {
    $p = RoundPath (16 + $i * 0.6) (15 + $i * 0.9) (168 - $i * 1.2) (206 - $i * 1.2) 10
    $b = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb([int](14 / $i), 0, 0, 0))
    $g.FillPath($b, $p); $b.Dispose(); $p.Dispose()
  }

  # 候选窗主体
  $card = RoundPath 16 12 168 206 10
  $g.FillPath((BrushOf $t.back), $card)
  $pen = New-Object System.Drawing.Pen ((C $t.border)), 1
  $g.DrawPath($pen, $card)
  $pen.Dispose(); $card.Dispose()

  # 预编辑行
  $fPre = New-Object System.Drawing.Font ($fontName, 11.5, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $sf = New-Object System.Drawing.StringFormat
  $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap
  $g.DrawString('wenshu shu ru fa', $fPre, (BrushOf $t.text), 28, 24, $sf)
  $wPre = $g.MeasureString('wenshu shu ru fa ', $fPre).Width
  $fArr = New-Object System.Drawing.Font ('Segoe UI Symbol', 10, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $g.DrawString([string][char]0x203A, $fArr, (BrushOf $t.comment), 28 + $wPre - 4, 25, $sf)
  $linePen = New-Object System.Drawing.Pen ((C $t.line), 1)
  $g.DrawLine($linePen, 28, 45, 172, 45)
  $linePen.Dispose()

  # 候选
  $cands = @('文枢输入法', '文枢', '文书', '文字', '文殊')
  $fCand = New-Object System.Drawing.Font ($fontName, 14, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $fNum  = New-Object System.Drawing.Font ('Segoe UI', 11, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $rowTop = 53
  for ($i = 0; $i -lt $cands.Count; $i++) {
    $y = $rowTop + $i * 30
    if ($i -eq 0) {
      $pill = RoundPath 24 ($y - 4) 152 29 8
      $g.FillPath((BrushOf $t.hiliteBack), $pill)
      $pill.Dispose()
      $g.DrawString([string]($i + 1), $fNum, (BrushOf $t.hiliteText), 33, $y + 2, $sf)
      $g.DrawString($cands[$i], $fCand, (BrushOf $t.hiliteText), 50, $y, $sf)
    } else {
      $g.DrawString([string]($i + 1), $fNum, (BrushOf $t.label), 33, $y + 2, $sf)
      $g.DrawString($cands[$i], $fCand, (BrushOf $t.text), 50, $y, $sf)
    }
  }

  # 底部品牌小字
  $fBrand = New-Object System.Drawing.Font ('Segoe UI', 8, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
  $g.DrawString('WENSHU IME', $fBrand, (BrushOf $t.comment), 28, 198, $sf)

  $g.Dispose()
  $small = New-Object System.Drawing.Bitmap $W, $H
  $g2 = [System.Drawing.Graphics]::FromImage($small)
  $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g2.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g2.DrawImage($bmp, 0, 0, $W, $H)
  $g2.Dispose(); $bmp.Dispose()
  $out = Join-Path $OutDir $file
  $small.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
  $small.Dispose()
  Write-Output ("wrote {0} ({1} bytes)" -f $out, (Get-Item $out).Length)
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$light = @{ back='ffffff'; border='e9e9e7'; text='141414'; label='a6a6a2'; comment='8b8b87'; line='ecece9'; hiliteBack='141414'; hiliteText='ffffff' }
$dark  = @{ back='1a1a1a'; border='3a3a3a'; text='f2f2f2'; label='8f8f8f'; comment='8a8a8a'; line='2c2c2c'; hiliteBack='f2f2f2'; hiliteText='111111' }
Draw-Preview 'color_scheme_wenshu_ink.png' $light
Draw-Preview 'color_scheme_wenshu_ink_dark.png' $dark