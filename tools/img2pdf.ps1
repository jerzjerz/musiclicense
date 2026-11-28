# Bundle page images (PNG/JPG) into a plain, unencrypted PDF -- one image per page.
#
# Why: some receipts arrive as password-locked PDFs (KakaoPay, RC4 /Filter /Standard).
# pdfrender.ps1 -Password renders the pages (= decrypts); this rebuilds a clean PDF
# that the OA upload accepts without a password.
#
# Why not Edge --print-to-pdf: when the user's Edge is already running, a new
# headless instance attaches to it and exits without writing a file (silent failure).
# Hand-writing a DCTDecode image-XObject PDF is deterministic.
#
# usage: img2pdf.ps1 -Images <p1.png>[,<p2.png>...] -Out <out.pdf> [-MaxWidth 2000] [-Quality 85] [-PageWidthPt 595]
#
# Verify afterwards: the output must load in WinRT WITHOUT a password and contain no /Encrypt.

param([Parameter(Mandatory=$true)][string[]]$Images,
      [Parameter(Mandatory=$true)][string]$Out,
      [int]$MaxWidth = 2000,
      [long]$Quality = 85,
      [double]$PageWidthPt = 595.0)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$inv = [System.Globalization.CultureInfo]::InvariantCulture
$jpegCodec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$encParams = New-Object System.Drawing.Imaging.EncoderParameters(1)
$encParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, $Quality)

function ConvertTo-JpegPage([string]$path) {
    # Flatten onto white (rendered PNGs may carry alpha) and cap the width.
    $full = (Resolve-Path -LiteralPath $path).Path
    $src = [System.Drawing.Image]::FromFile($full)
    try {
        $pw = $src.Width; $ph = $src.Height
        if ($pw -gt $MaxWidth) { $ph = [int][math]::Round($ph * $MaxWidth / $pw); $pw = $MaxWidth }
        $bmp = New-Object System.Drawing.Bitmap($pw, $ph, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.Clear([System.Drawing.Color]::White)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($src, 0, 0, $pw, $ph)
        $g.Dispose()
        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, $jpegCodec, $encParams)
        $bmp.Dispose()
        return @{ Bytes = $ms.ToArray(); PxW = $pw; PxH = $ph }
    } finally { $src.Dispose() }
}

# NOTE: PS variables are case-insensitive -- the stream is $buf, never $out (that is $Out, the path).
$buf   = New-Object System.IO.MemoryStream
$ascii = [System.Text.Encoding]::ASCII
$off   = @{}
function Write-Pdf([string]$s) { $b = $ascii.GetBytes($s); $buf.Write($b, 0, $b.Length) }
function Format-Num([double]$v) { $v.ToString('0.##', $inv) }

$pages = @()
foreach ($img in $Images) { $pages += ,(ConvertTo-JpegPage $img) }
$n = $pages.Count
if ($n -eq 0) { throw 'no images' }

Write-Pdf "%PDF-1.4`n%"
$bin = [byte[]](0xE2, 0xE3, 0xCF, 0xD3, 0x0A); $buf.Write($bin, 0, $bin.Length)

$off[1] = $buf.Position
Write-Pdf "1 0 obj`n<< /Type /Catalog /Pages 2 0 R >>`nendobj`n"

$kids = (0..($n - 1) | ForEach-Object { "$(3 + 3 * $_) 0 R" }) -join ' '
$off[2] = $buf.Position
Write-Pdf "2 0 obj`n<< /Type /Pages /Kids [$kids] /Count $n >>`nendobj`n"

for ($i = 0; $i -lt $n; $i++) {
    $pg = $pages[$i]
    $pageObj = 3 + 3 * $i; $contObj = $pageObj + 1; $imgObj = $pageObj + 2
    $wPt = $PageWidthPt
    $hPt = $PageWidthPt * $pg.PxH / $pg.PxW
    $W = Format-Num $wPt; $H = Format-Num $hPt

    $off[$pageObj] = $buf.Position
    Write-Pdf "$pageObj 0 obj`n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $W $H] /Resources << /XObject << /Im0 $imgObj 0 R >> >> /Contents $contObj 0 R >>`nendobj`n"

    $content = "q $W 0 0 $H 0 0 cm /Im0 Do Q"
    $off[$contObj] = $buf.Position
    Write-Pdf "$contObj 0 obj`n<< /Length $($content.Length) >>`nstream`n$content`nendstream`nendobj`n"

    $off[$imgObj] = $buf.Position
    Write-Pdf "$imgObj 0 obj`n<< /Type /XObject /Subtype /Image /Width $($pg.PxW) /Height $($pg.PxH) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length $($pg.Bytes.Length) >>`nstream`n"
    $buf.Write($pg.Bytes, 0, $pg.Bytes.Length)
    Write-Pdf "`nendstream`nendobj`n"
}

$size = 3 + 3 * $n
$xref = $buf.Position
Write-Pdf "xref`n0 $size`n0000000000 65535 f `n"
for ($k = 1; $k -lt $size; $k++) { Write-Pdf (('{0:D10} 00000 n ' -f $off[$k]) + "`n") }   # 20 bytes per entry
Write-Pdf "trailer`n<< /Size $size /Root 1 0 R >>`nstartxref`n$xref`n%%EOF`n"

$outFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
[System.IO.File]::WriteAllBytes($outFull, $buf.ToArray())
Write-Host ("{0} : {1} page(s), {2:N0} bytes" -f $outFull, $n, $buf.Length)
