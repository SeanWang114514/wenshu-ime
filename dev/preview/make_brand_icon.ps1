param(
  [string]$SourcePng,
  [string]$BrandIco,
  [string]$SettingsIco,
  [string]$LegacyPreviewIco
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
if (-not $SourcePng) { $SourcePng = Join-Path $PSScriptRoot 'wenshu-brand-1024.png' }
if (-not $BrandIco) { $BrandIco = Join-Path $repoRoot 'dev\tray-brand\src\brand.ico' }
if (-not $SettingsIco) { $SettingsIco = Join-Path $repoRoot 'VMenuSettingsRs\app.ico' }
if (-not $LegacyPreviewIco) { $LegacyPreviewIco = Join-Path $repoRoot 'dev\icons\wenshu-v2\brand.ico' }

function New-RoundedPath([single]$X, [single]$Y, [single]$Width, [single]$Height, [single]$Radius) {
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $diameter = $Radius * 2
  $path.AddArc($X, $Y, $diameter, $diameter, 180, 90)
  $path.AddArc($X + $Width - $diameter, $Y, $diameter, $diameter, 270, 90)
  $path.AddArc($X + $Width - $diameter, $Y + $Height - $diameter, $diameter, $diameter, 0, 90)
  $path.AddArc($X, $Y + $Height - $diameter, $diameter, $diameter, 90, 90)
  $path.CloseFigure()
  return $path
}

function New-BrandBitmap([int]$Size) {
  $bitmap = New-Object System.Drawing.Bitmap $Size, $Size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $graphics.Clear([System.Drawing.Color]::Transparent)
  $graphics.ScaleTransform($Size / 1024.0, $Size / 1024.0)

  $background = New-RoundedPath 42 42 940 940 238
  $blue = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 49, 95, 234))
  $graphics.FillPath($blue, $background)
  $blue.Dispose()
  $background.Dispose()

  $paper = New-RoundedPath 248 220 528 442 112
  $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 255, 252, 244))
  $graphics.FillPath($white, $paper)
  $paper.Dispose()

  $tail = New-Object System.Drawing.Drawing2D.GraphicsPath
  $tail.AddPolygon([System.Drawing.PointF[]]@(
    (New-Object System.Drawing.PointF(360, 610)),
    (New-Object System.Drawing.PointF(310, 790)),
    (New-Object System.Drawing.PointF(520, 650))
  ))
  $graphics.FillPath($white, $tail)
  $tail.Dispose()

  $ink = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 38, 63, 132))
  foreach ($bar in @(@(352, 360, 620, 402), @(352, 462, 565, 504), @(352, 564, 496, 606))) {
    $line = New-RoundedPath $bar[0] $bar[1] ($bar[2] - $bar[0]) ($bar[3] - $bar[1]) 21
    $graphics.FillPath($ink, $line)
    $line.Dispose()
  }
  $ink.Dispose()

  $accent = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(255, 255, 91, 69))
  $graphics.FillEllipse($accent, 650, 472, 56, 56)
  $accent.Dispose()

  $graphics.Dispose()
  return $bitmap
}

function Get-PngBytes([int]$Size) {
  $bitmap = New-BrandBitmap $Size
  $stream = New-Object System.IO.MemoryStream
  $bitmap.Save($stream, [System.Drawing.Imaging.ImageFormat]::Png)
  $bitmap.Dispose()
  $bytes = $stream.ToArray()
  $stream.Dispose()
  return ,$bytes
}

function Write-Ico([string]$Path, [int[]]$Sizes) {
  $frames = foreach ($size in $Sizes) { [pscustomobject]@{ Size = $size; Bytes = (Get-PngBytes $size) } }
  $stream = New-Object System.IO.MemoryStream
  $writer = New-Object System.IO.BinaryWriter $stream
  $writer.Write([uint16]0)
  $writer.Write([uint16]1)
  $writer.Write([uint16]$frames.Count)
  $offset = 6 + 16 * $frames.Count
  foreach ($frame in $frames) {
    $dim = if ($frame.Size -eq 256) { [byte]0 } else { [byte]$frame.Size }
    $writer.Write($dim)
    $writer.Write($dim)
    $writer.Write([byte]0)
    $writer.Write([byte]0)
    $writer.Write([uint16]1)
    $writer.Write([uint16]32)
    $writer.Write([uint32]$frame.Bytes.Length)
    $writer.Write([uint32]$offset)
    $offset += $frame.Bytes.Length
  }
  foreach ($frame in $frames) { $writer.Write([byte[]]$frame.Bytes) }
  $writer.Flush()
  [System.IO.File]::WriteAllBytes($Path, $stream.ToArray())
  $writer.Dispose()
  $stream.Dispose()
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $SourcePng), (Split-Path -Parent $BrandIco), (Split-Path -Parent $SettingsIco), (Split-Path -Parent $LegacyPreviewIco) | Out-Null
$preview = New-BrandBitmap 1024
$preview.Save($SourcePng, [System.Drawing.Imaging.ImageFormat]::Png)
$preview.Dispose()
foreach ($path in @($BrandIco, $SettingsIco, $LegacyPreviewIco)) {
  Write-Ico $path @(16, 20, 24, 32, 48, 64, 128, 256)
  Write-Output ("{0}  {1} bytes" -f $path, (Get-Item -LiteralPath $path).Length)
}
Write-Output ("{0}  {1} bytes" -f $SourcePng, (Get-Item -LiteralPath $SourcePng).Length)
