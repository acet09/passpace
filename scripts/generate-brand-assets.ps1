$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$root = Split-Path -Parent $PSScriptRoot
$resources = Join-Path $root 'android/app/src/main/res'
[xml]$source = Get-Content -Raw -LiteralPath (Join-Path $root 'assets/pace-mark.svg')
$svg = $source.DocumentElement
$rect = $svg.SelectSingleNode("*[local-name()='rect']")
$group = $svg.SelectSingleNode("*[local-name()='g']")
$path = $group.SelectSingleNode("*[local-name()='path']")
$size = [int]$rect.GetAttribute('width')
$radius = [int]$rect.GetAttribute('rx')
$offset = [regex]::Matches($group.GetAttribute('transform'), '\d+')
$shiftX = [int]$offset[0].Value
$shiftY = [int]$offset[1].Value
$segments = [regex]::Matches($path.GetAttribute('d'), 'M(\d+) (\d+) H(\d+) L(\d+) (\d+) H(\d+) Z')
if ($segments.Count -ne 2 -or $size -ne [int]$rect.GetAttribute('height')) {
    throw 'Expected the square Pace Mark and its two parallelograms.'
}

$background = $rect.GetAttribute('fill')
$foreground = $path.GetAttribute('fill')
$far = $size - $radius
$outline = "M$radius,0 H$far A$radius,$radius 0 0,1 $size,$radius V$far A$radius,$radius 0 0,1 $far,$size H$radius A$radius,$radius 0 0,1 0,$far V$radius A$radius,$radius 0 0,1 $radius,0 Z"
@"
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="48dp" android:height="48dp"
    android:viewportWidth="$size" android:viewportHeight="$size">
    <!-- Generated from assets/pace-mark.svg by scripts/generate-brand-assets.ps1. -->
    <path android:fillColor="$background" android:pathData="$outline"/>
    <group android:translateX="$shiftX" android:translateY="$shiftY">
        <path android:fillColor="$foreground" android:pathData="$($path.GetAttribute('d'))"/>
    </group>
</vector>
"@ | Set-Content -Encoding utf8 -LiteralPath (Join-Path $resources 'drawable/passpace_icon.xml')

$rounded = [Drawing.Drawing2D.GraphicsPath]::new()
$diameter = 2 * $radius
$corner = $size - $diameter
$rounded.AddArc(0, 0, $diameter, $diameter, 180, 90)
$rounded.AddArc($corner, 0, $diameter, $diameter, 270, 90)
$rounded.AddArc($corner, $corner, $diameter, $diameter, 0, 90)
$rounded.AddArc(0, $corner, $diameter, $diameter, 90, 90)
$rounded.CloseFigure()
$backBrush = [Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml($background))
$markBrush = [Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml($foreground))

function Save-Mark([string]$destination, [int]$pixels) {
    $bitmap = [Drawing.Bitmap]::new($pixels, $pixels)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.ScaleTransform($pixels / $size, $pixels / $size)
        $graphics.FillPath($backBrush, $rounded)
        $graphics.TranslateTransform($shiftX, $shiftY)
        foreach ($segment in $segments) {
            $x0, $y0, $x1, $x2, $y2, $x3 = 1..6 | ForEach-Object { [int]$segment.Groups[$_].Value }
            $points = [Drawing.Point[]]@(
                [Drawing.Point]::new($x0, $y0)
                [Drawing.Point]::new($x1, $y0)
                [Drawing.Point]::new($x2, $y2)
                [Drawing.Point]::new($x3, $y2)
            )
            $graphics.FillPolygon($markBrush, $points)
        }
        $bitmap.Save($destination, [Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

try {
    Save-Mark (Join-Path $root 'assets/passpace_launcher.png') 512
    $densities = [ordered]@{ mdpi = 48; hdpi = 72; xhdpi = 96; xxhdpi = 144; xxxhdpi = 192 }
    foreach ($density in $densities.Keys) {
        Save-Mark (Join-Path $resources "mipmap-$density/ic_launcher.png") $densities[$density]
    }
} finally {
    $rounded.Dispose()
    $backBrush.Dispose()
    $markBrush.Dispose()
}
