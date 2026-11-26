<#
.SYNOPSIS
  Dump a .docx body as plain text with tracked-change and comment markers.

  {+AUTHOR+ inserted text}   {-AUTHOR- deleted text}   (nested: {+A+ {-B- text}} = B deleted A's insertion)
  [cN> ... <cN]  comment range    [cN]  comment reference    {+P+} / {-P-}  paragraph mark inserted/deleted
  Tables: "TABLE>>" ... "<<TABLE"; cells joined by ' || ', paragraphs inside a cell by ' // '.
  Paragraph lines are prefixed Pnnn| (nnn = running paragraph index, table cells included).

.EXAMPLE
  tools\docx-redline-text.ps1 -Docx "C:\path\contract.docx" -Out body.txt
  tools\docx-redline-text.ps1 -Docx "C:\path\contract.docx" -Comments      # append comments.xml dump

.NOTES
  No python/pandoc needed: System.IO.Compression + XmlDocument only.
  Read the docx from a copy if Word has it open (OneDrive paths are fine).
#>
param(
  [Parameter(Mandatory=$true)][string]$Docx,
  [string]$Out,
  [switch]$Comments
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$W = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'

function Load-Part([System.IO.Compression.ZipArchive]$zip, [string]$name) {
  $e = $zip.GetEntry($name); if (-not $e) { return $null }
  $xd = New-Object System.Xml.XmlDocument; $xd.PreserveWhitespace = $true
  $s = $e.Open(); try { $xd.Load($s) } finally { $s.Close() }
  $xd
}
function NodeText($n) {
  $s = ''
  foreach ($c in $n.ChildNodes) {
    switch ($c.LocalName) {
      't'                 { $s += $c.InnerText }
      'delText'           { $s += $c.InnerText }
      'tab'               { $s += "`t" }
      'br'                { $s += "`n" }
      'commentReference'  { $s += '[c' + $c.GetAttribute('id', $W) + ']' }
      'commentRangeStart' { $s += '[c' + $c.GetAttribute('id', $W) + '>' }
      'commentRangeEnd'   { $s += '<c' + $c.GetAttribute('id', $W) + ']' }
      'ins'               { $s += '{+' + $c.GetAttribute('author', $W) + '+ ' + (NodeText $c) + '}' }
      'del'               { $s += '{-' + $c.GetAttribute('author', $W) + '- ' + (NodeText $c) + '}' }
      'moveTo'            { $s += '{>' + $c.GetAttribute('author', $W) + '> ' + (NodeText $c) + '}' }
      'moveFrom'          { $s += '{<' + $c.GetAttribute('author', $W) + '< ' + (NodeText $c) + '}' }
      'r'                 { $s += (NodeText $c) }
      'hyperlink'         { $s += (NodeText $c) }
      'smartTag'          { $s += (NodeText $c) }
      'sdt'               { $s += (NodeText $c) }
      'sdtContent'        { $s += (NodeText $c) }
      'fldSimple'         { $s += (NodeText $c) }
      default             { }
    }
  }
  $s
}
function ParaText($p) {
  $s = NodeText $p
  $pr = $null
  foreach ($c in $p.ChildNodes) { if ($c.LocalName -eq 'pPr') { foreach ($d in $c.ChildNodes) { if ($d.LocalName -eq 'rPr') { $pr = $d } } } }
  if ($pr) {
    foreach ($d in $pr.ChildNodes) {
      if ($d.LocalName -eq 'ins') { $s += ' {+P+}' }
      if ($d.LocalName -eq 'del') { $s += ' {-P-}' }
    }
  }
  $s
}
$lines = New-Object System.Collections.Generic.List[string]
$script:i = 0
function Walk($container, [string]$indent) {
  foreach ($blk in $container.ChildNodes) {
    switch ($blk.LocalName) {
      'p'   { $script:i++; $lines.Add(('{0}P{1:d3}| {2}' -f $indent, $script:i, (ParaText $blk))) }
      'tbl' {
        $lines.Add($indent + 'TABLE>>')
        $ri = 0
        foreach ($tr in $blk.ChildNodes) {
          if ($tr.LocalName -ne 'tr') { continue }
          $ri++
          $cells = @()
          foreach ($tc in $tr.ChildNodes) {
            if ($tc.LocalName -ne 'tc') { continue }
            $ct = @()
            foreach ($cp in $tc.ChildNodes) { if ($cp.LocalName -eq 'p') { $script:i++; $ct += (ParaText $cp) } elseif ($cp.LocalName -eq 'tbl') { $ct += '[nested table]' } }
            $cells += ($ct -join ' // ')
          }
          $lines.Add(('{0}  R{1}| {2}' -f $indent, $ri, ($cells -join ' || ')))
        }
        $lines.Add($indent + '<<TABLE')
      }
      'sdt' { foreach ($c in $blk.ChildNodes) { if ($c.LocalName -eq 'sdtContent') { Walk $c $indent } } }
      default { }
    }
  }
}

$zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
try {
  $doc = Load-Part $zip 'word/document.xml'
  if (-not $doc) { throw "word/document.xml not found in $Docx" }
  $body = $null
  foreach ($c in $doc.DocumentElement.ChildNodes) { if ($c.LocalName -eq 'body') { $body = $c } }
  Walk $body ''
  if ($Comments) {
    $cm = Load-Part $zip 'word/comments.xml'
    $lines.Add('')
    $lines.Add('=== COMMENTS ===')
    if ($cm) {
      foreach ($c in $cm.DocumentElement.ChildNodes) {
        if ($c.LocalName -ne 'comment') { continue }
        $paras = @(); foreach ($p in $c.ChildNodes) { if ($p.LocalName -eq 'p') { $paras += (ParaText $p) } }
        $lines.Add(('[c{0}] {1} ({2}): {3}' -f $c.GetAttribute('id', $W), $c.GetAttribute('author', $W), $c.GetAttribute('date', $W), ($paras -join ' / ')))
      }
    } else { $lines.Add('(no comments.xml)') }
  }
} finally { $zip.Dispose() }

if ($Out) {
  [IO.File]::WriteAllLines($Out, $lines, (New-Object System.Text.UTF8Encoding($false)))
  Write-Output ("{0} lines -> {1}" -f $lines.Count, $Out)
} else {
  $lines
}
