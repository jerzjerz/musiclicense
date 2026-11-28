# Inline a page's local assets as data: URIs so it ships as ONE .html file.
#
# Why: a PDF cannot play video; a folder of HTML + clips/ breaks the moment
# someone opens the .html from inside a zip. One self-contained file opens in
# any browser, offline, with <video>/<audio> playing.
#
# What it rewrites: src / data-src / poster / href attribute values that point
# at a relative local file with a known media extension (jpg png gif webp svg
# mp4 webm mp3 wav m4a woff woff2 ttf css js). Absolute URLs, #anchors and
# existing data: URIs are left alone. data-src is for assets that a script
# assigns at runtime (e.g. audio snippets) -- the script reads the attribute.
#
# usage: html-inline.ps1 -In <page.html> -Out <single.html>
#   -In   source page; assets resolve relative to its folder
#   -Out  single-file result (UTF-8, no BOM)

param(
    [Parameter(Mandatory=$true)][string]$In,
    [Parameter(Mandatory=$true)][string]$Out
)
$ErrorActionPreference = 'Stop'

$In   = (Resolve-Path $In).Path
$base = Split-Path $In -Parent
$html = [System.IO.File]::ReadAllText($In, [System.Text.Encoding]::UTF8)

$mime = @{
    '.jpg'='image/jpeg'; '.jpeg'='image/jpeg'; '.png'='image/png'; '.gif'='image/gif'
    '.webp'='image/webp'; '.svg'='image/svg+xml'
    '.mp4'='video/mp4'; '.webm'='video/webm'
    '.mp3'='audio/mpeg'; '.wav'='audio/wav'; '.m4a'='audio/mp4'
    '.woff2'='font/woff2'; '.woff'='font/woff'; '.ttf'='font/ttf'
    '.css'='text/css'; '.js'='text/javascript'
}

$script:count   = 0
$script:bytesIn = 0
$script:missing = New-Object System.Collections.Generic.List[string]
$script:skipped = New-Object System.Collections.Generic.List[string]

# attr="path" where path has no scheme, is not protocol-relative, not #anchor, not data:
$pattern = '(?<attr>\b(?:src|data-src|poster|href))="(?<path>(?![A-Za-z][A-Za-z0-9+.\-]*:|//|#|data:)[^"]+)"'

$eval = [System.Text.RegularExpressions.MatchEvaluator]{
    param($m)
    $rel = $m.Groups['path'].Value
    $ext = [System.IO.Path]::GetExtension(($rel -split '[?#]')[0]).ToLower()
    if (-not $mime.ContainsKey($ext)) { return $m.Value }          # e.g. href="other.html"
    $file = Join-Path $base (($rel -split '[?#]')[0] -replace '/', '\')
    if (-not (Test-Path -LiteralPath $file)) { $script:missing.Add($rel); return $m.Value }
    $bytes = [System.IO.File]::ReadAllBytes($file)
    $script:count++
    $script:bytesIn += $bytes.Length
    return ('{0}="data:{1};base64,{2}"' -f $m.Groups['attr'].Value, $mime[$ext], [Convert]::ToBase64String($bytes))
}

$result = [System.Text.RegularExpressions.Regex]::Replace($html, $pattern, $eval)

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$outDir = Split-Path $Out -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }
[System.IO.File]::WriteAllText($Out, $result, $utf8NoBom)

$outLen = (Get-Item -LiteralPath $Out).Length
Write-Output ("inlined {0} assets ({1:N1} MB raw) -> {2} ({3:N1} MB)" -f $script:count, ($script:bytesIn/1MB), $Out, ($outLen/1MB))
if ($script:missing.Count -gt 0) {
    Write-Warning ("{0} referenced file(s) not found, left as-is:" -f $script:missing.Count)
    $script:missing | Sort-Object -Unique | ForEach-Object { Write-Warning ("  " + $_) }
}
