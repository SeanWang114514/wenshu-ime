param([string]$Keys='1', [string]$Out='')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$script:form = New-Object Windows.Forms.Form
$script:form.Text = 'IME PROBE'
$script:form.Width = 900; $script:form.Height = 260
$script:form.StartPosition = 'Manual'
$script:form.Left = 80; $script:form.Top = 80
$script:form.TopMost = $true
$script:tb = New-Object Windows.Forms.TextBox
$script:tb.Multiline = $true
$script:tb.Dock = 'Fill'
$script:tb.Font = New-Object Drawing.Font('Microsoft YaHei UI', 16)
$script:form.Controls.Add($script:tb)

$script:t1 = New-Object Windows.Forms.Timer
$script:t1.Interval = 600
$script:t1.Add_Tick({
  $script:t1.Stop()
  $script:form.Activate()
  $script:tb.Focus()
  Start-Sleep -Milliseconds 250
  foreach ($ch in $Keys.Split(',')) {
    if ($ch -eq 'space') { [System.Windows.Forms.SendKeys]::SendWait(' ') }
    elseif ($ch -eq 'enter') { [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') }
    elseif ($ch -eq 'back') { [System.Windows.Forms.SendKeys]::SendWait('{BACKSPACE}') }
    else { [System.Windows.Forms.SendKeys]::SendWait($ch) }
    Start-Sleep -Milliseconds 180
  }
})

$script:t2 = New-Object Windows.Forms.Timer
$script:t2.Interval = 2600
$script:t2.Add_Tick({
  $script:t2.Stop()
  if ($Out -ne '') {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
    $bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
  }
  $txt = $script:tb.Text
  $hex = ($txt.ToCharArray() | ForEach-Object { '{0:X4}' -f [int]$_ }) -join ' '
  $lines = @('TEXT_LEN=' + $txt.Length, 'TEXT_HEX=' + $hex, 'TEXT_RAW=' + $txt)
  $lines | Set-Content -Path (Join-Path $env:TEMP 'probe-out.txt') -Encoding UTF8
  $script:form.Close()
})

$script:form.Add_Shown({ $script:t1.Start(); $script:t2.Start() })
[System.Windows.Forms.Application]::Run($script:form)
