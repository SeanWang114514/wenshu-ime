param([string]$Keys='1', [string]$Out='')
$log = Join-Path $env:TEMP 'probe-log.txt'
function L($m) { Add-Content -Path $log -Value $m }
L ('PSVER=' + $PSVersionTable.PSVersion.ToString() + ' STA=' + [Threading.Thread]::CurrentThread.ApartmentState)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$form = New-Object Windows.Forms.Form
$form.Text = 'IME PROBE'
$form.Width = 900; $form.Height = 240
$form.StartPosition = 'Manual'
$form.Left = 120; $form.Top = 120
$form.TopMost = $true
$tb = New-Object Windows.Forms.TextBox
$tb.Multiline = $true
$tb.Dock = 'Fill'
$tb.Font = New-Object Drawing.Font('Microsoft YaHei UI', 16)
$form.Controls.Add($tb)
$t1 = New-Object Windows.Forms.Timer
$t1.Interval = 700
$t1.Add_Tick({
  $t1.Stop()
  L 'TICK1'
  $form.Activate()
  $tb.Focus()
  Start-Sleep -Milliseconds 300
  foreach ($ch in $Keys.Split(',')) {
    try { [System.Windows.Forms.SendKeys]::SendWait($ch); L ('SENT ' + $ch) } catch { L ('ERR ' + $_.Exception.Message) }
    Start-Sleep -Milliseconds 180
  }
})
$t2 = New-Object Windows.Forms.Timer
$t2.Interval = 3000
$t2.Add_Tick({
  $t2.Stop()
  L 'TICK2'
  if ($Out -ne '') {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
    $bmp.Save($Out, [Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
  }
  $txt = $tb.Text
  L ('TEXT_LEN=' + $txt.Length)
  L ('TEXT_RAW=' + $txt)
  $form.Close()
})
$form.Add_Shown({ L 'SHOWN'; $t1.Start(); $t2.Start() })
L 'BEFORE_RUN'
[System.Windows.Forms.Application]::Run($form)
L 'AFTER_RUN'
