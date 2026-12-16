Add-Type -AssemblyName System.Drawing

$outDir = Join-Path $PSScriptRoot '..\ZoneHunt\Assets.xcassets\AppIcon.appiconset'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$size = 1024
# 24-bit RGB without an alpha channel: iOS app icons must be fully opaque.
$bmp = New-Object System.Drawing.Bitmap($size, $size, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality

$rect = New-Object System.Drawing.Rectangle(0, 0, $size, $size)
$bg = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    $rect,
    [System.Drawing.Color]::FromArgb(255, 10, 30, 26),
    [System.Drawing.Color]::FromArgb(255, 4, 10, 9),
    45.0)
$g.FillRectangle($bg, $rect)

# Soft radial glow behind the radar.
$glowPath = New-Object System.Drawing.Drawing2D.GraphicsPath
$glowPath.AddEllipse(190, 190, 644, 644)
$glowBrush = New-Object System.Drawing.Drawing2D.PathGradientBrush($glowPath)
$glowBrush.CenterColor = [System.Drawing.Color]::FromArgb(70, 92, 242, 178)
$glowBrush.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 92, 242, 178))
$g.FillPath($glowBrush, $glowPath)

function Draw-Ring([int]$radius, [int]$width, [int]$alpha) {
    $pen = New-Object System.Drawing.Pen(
        [System.Drawing.Color]::FromArgb($alpha, 92, 242, 178), $width)
    $r = $radius * 2
    $g.DrawEllipse($pen, 512 - $radius, 512 - $radius, $r, $r)
    $pen.Dispose()
}

Draw-Ring 396 4 90
Draw-Ring 300 6 140
Draw-Ring 204 8 200

$innerBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(46, 92, 242, 178))
$g.FillEllipse($innerBrush, 512 - 204, 512 - 204, 408, 408)

$coreGlow = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 92, 242, 178))
$g.FillEllipse($coreGlow, 512 - 78, 512 - 78, 156, 156)
$core = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 92, 242, 178))
$g.FillEllipse($core, 512 - 42, 512 - 42, 84, 84)

# Orange target dot with a halo.
$halo = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(70, 255, 158, 66))
$g.FillEllipse($halo, 732 - 58, 292 - 58, 116, 116)
$orange = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 255, 158, 66))
$g.FillEllipse($orange, 732 - 30, 292 - 30, 60, 60)

$small = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220, 255, 158, 66))
$g.FillEllipse($small, 296 - 14, 748 - 14, 28, 28)

$crossPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(110, 92, 242, 178), 4)
$g.DrawLine($crossPen, 512, 60, 512, 150)
$g.DrawLine($crossPen, 512, 874, 512, 964)
$g.DrawLine($crossPen, 60, 512, 150, 512)
$g.DrawLine($crossPen, 874, 512, 964, 512)

$path = Join-Path $outDir 'AppIcon.png'
$bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose()
$bmp.Dispose()
Write-Output "wrote $path"
